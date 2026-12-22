import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../l10n/patient_locale_service.dart';
import '../services/api_service.dart';
import '../services/patient_problem_service.dart';
import '../services/session_service.dart';
import '../services/supabase_service.dart';

/// Real-Time 1-on-1 Chat Modal
/// Supports instant optimistic messaging, Supabase Realtime subscription + 2-second polling,
/// read receipts, and RBAC-enforced backend persistence.
class WhatsAppChatModal extends StatefulWidget {
  final String patientName;
  final String doctorName;
  final String currentUserRole; // 'Patient' | 'Dentist' | 'Clinic' | 'Admin'
  final String? patientId;
  final String? doctorId;
  final String? clinicName;
  final String? clinicPhone;
  final String? roomIdOverride;

  const WhatsAppChatModal({
    super.key,
    required this.patientName,
    required this.doctorName,
    required this.currentUserRole,
    this.patientId,
    this.doctorId,
    this.clinicName,
    this.clinicPhone,
    this.roomIdOverride,
  });

  static void show(
    BuildContext context, {
    required String patientName,
    required String doctorName,
    required String currentUserRole,
    String? patientId,
    String? doctorId,
    String? clinicName,
    String? clinicPhone,
    String? roomIdOverride,
  }) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => WhatsAppChatModal(
        patientName: patientName,
        doctorName: doctorName,
        currentUserRole: currentUserRole,
        patientId: patientId,
        doctorId: doctorId,
        clinicName: clinicName,
        clinicPhone: clinicPhone,
        roomIdOverride: roomIdOverride,
      ),
    );
  }

  @override
  State<WhatsAppChatModal> createState() => _WhatsAppChatModalState();
}

class _WhatsAppChatModalState extends State<WhatsAppChatModal>
    with WidgetsBindingObserver {
  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ApiService _apiService = ApiService();
  final PatientProblemService _problemService = PatientProblemService();

  late String _roomId;
  List<dynamic> _messages = [];
  bool _isLoading = true;
  bool _isSending = false;
  String? _errorBanner;
  Timer? _pollTimer;
  RealtimeChannel? _realtimeChannel;

  bool get _isDentist => widget.currentUserRole.toLowerCase().contains('dentist') || widget.currentUserRole.toLowerCase().contains('doctor');
  bool get _isClinic {
    final lower = widget.currentUserRole.trim().toLowerCase();
    return lower == 'clinic' ||
        lower == 'clinic_admin' ||
        lower == 'clinic_manager' ||
        lower == 'clinicmanager';
  }
  bool get _isAdmin => widget.currentUserRole.toLowerCase().contains('admin');
  bool get _isPatient => widget.currentUserRole.trim().toLowerCase() == 'patient';
  String _tr(String key, String fallback) => _isPatient ? PatientLocaleService().t(key) : fallback;

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  String get _currentUserId {
    final sessId = SessionService().currentSession?.canonicalUserId ?? '';
    if (sessId.isNotEmpty) return sessId;
    return SupabaseService.safeCurrentUser?.id ?? '';
  }

  String get _counterpartName => (_isDentist || _isClinic)
      ? (widget.patientName.isNotEmpty ? widget.patientName : 'Patient')
      : (widget.doctorName.isNotEmpty ? widget.doctorName : 'Doctor');

  /// Resolves the public Clinic Contact Number for this consultation chat.
  /// Strictly NEVER falls back to an individual doctor's personal phone.
  String get _resolvedClinicPhone {
    final explicit = (widget.clinicPhone ?? '').trim();
    if (explicit.isNotEmpty) return explicit;
    final targetDocId = (widget.doctorId ?? '').trim();
    final cleanDocName = widget.doctorName
        .replaceAll(RegExp(r'^Dr\.?\s*', caseSensitive: false), '')
        .trim()
        .toLowerCase();
    for (final d in _problemService.allDoctors) {
      final idMatches = targetDocId.isNotEmpty && (d.id == targetDocId || d.userId == targetDocId);
      final nameMatches = cleanDocName.isNotEmpty &&
          d.name.replaceAll(RegExp(r'^Dr\.?\s*', caseSensitive: false), '').trim().toLowerCase() == cleanDocName;
      if (idMatches || nameMatches) {
        if (d.hasClinicContact) return d.formattedClinicContact;
        final cName = d.clinicName.trim().toLowerCase();
        if (cName.isNotEmpty) {
          for (final c in _problemService.allClinics) {
            if (c.clinicName.trim().toLowerCase() == cName && c.phone.trim().isNotEmpty) {
              return c.phone.trim();
            }
          }
        }
      }
    }
    final explicitClinic = (widget.clinicName ?? '').trim().toLowerCase();
    if (explicitClinic.isNotEmpty) {
      for (final c in _problemService.allClinics) {
        if (c.clinicName.trim().toLowerCase() == explicitClinic && c.phone.trim().isNotEmpty) {
          return c.phone.trim();
        }
      }
    }
    return '';
  }

  String? _latestCounterpartParticipantUuid({String? excludeId}) {
    final selfId = _currentUserId.trim().toLowerCase();
    final patId = (widget.patientId ?? '').trim().toLowerCase();
    final excluded = (excludeId ?? '').trim().toLowerCase();
    for (int i = _messages.length - 1; i >= 0; i--) {
      final raw = _messages[i];
      if (raw is! Map) continue;
      final idStr = (raw['id'] ?? '').toString().trim();
      if (idStr.startsWith('temp_')) continue;
      final senderId = (raw['sender_id'] ?? (raw['sender'] is Map ? raw['sender']['id'] : null) ?? '')
          .toString()
          .trim();
      if (!_uuidPattern.hasMatch(senderId)) continue;
      final lower = senderId.toLowerCase();
      if (lower == selfId || (patId.isNotEmpty && lower == patId)) continue;
      if (excluded.isNotEmpty && lower == excluded) continue;
      final mType = (raw['type'] ?? '').toString().trim().toLowerCase();
      final role = (raw['sender'] is Map ? raw['sender']['role'] : null)?.toString().trim().toLowerCase() ?? '';
      if (mType == 'clinic' ||
          mType == 'doctor' ||
          role == 'clinic' ||
          role == 'dentist' ||
          role == 'doctor') {
        return senderId;
      }
    }
    return null;
  }

  String? _resolvePatientReceiverId() {
    final explicitDoctorId = (widget.doctorId ?? '').trim();
    if (explicitDoctorId.isEmpty) {
      return _latestCounterpartParticipantUuid();
    }
    // If every persisted counterpart message in this room came from a clinic/other
    // authorized participant (e.g., Devis Clinic) and none came from widget.doctorId,
    // reply directly to that active counterpart instead of triggering a 403 mismatch.
    bool sawExplicitDoctor = false;
    String? activeClinicSenderId;
    final explicitLower = explicitDoctorId.toLowerCase();
    final selfId = _currentUserId.trim().toLowerCase();
    final patId = (widget.patientId ?? '').trim().toLowerCase();
    for (final raw in _messages) {
      if (raw is! Map) continue;
      final idStr = (raw['id'] ?? '').toString().trim();
      if (idStr.startsWith('temp_')) continue;
      final senderId = (raw['sender_id'] ?? (raw['sender'] is Map ? raw['sender']['id'] : null) ?? '')
          .toString()
          .trim();
      final lower = senderId.toLowerCase();
      if (lower == selfId || (patId.isNotEmpty && lower == patId)) continue;
      if (lower == explicitLower) {
        sawExplicitDoctor = true;
        break;
      }
      final mType = (raw['type'] ?? '').toString().trim().toLowerCase();
      final role = (raw['sender'] is Map ? raw['sender']['role'] : null)?.toString().trim().toLowerCase() ?? '';
      if (_uuidPattern.hasMatch(senderId) && (mType == 'clinic' || role == 'clinic')) {
        activeClinicSenderId = senderId;
      }
    }
    if (!sawExplicitDoctor && activeClinicSenderId != null && activeClinicSenderId.isNotEmpty) {
      return activeClinicSenderId;
    }
    return explicitDoctorId;
  }

  String _computeEffectiveRoomId() {
    final cleanPatientId = (widget.patientId ?? '').trim();
    final cleanDoctorId = (widget.doctorId ?? '').trim();
    if (widget.roomIdOverride != null && widget.roomIdOverride!.trim().isNotEmpty) {
      return ApiService.normalizeRoomId(widget.roomIdOverride!);
    } else if (_uuidPattern.hasMatch(cleanPatientId) && _uuidPattern.hasMatch(cleanDoctorId)) {
      return ApiService.getChatRoomId(
        patientIdOrName: cleanPatientId,
        dentistIdOrName: cleanDoctorId,
      );
    } else {
      return ApiService.getChatRoomId(
        patientIdOrName: widget.patientName.isNotEmpty
            ? widget.patientName
            : (cleanPatientId.isNotEmpty ? cleanPatientId : 'PATIENT'),
        dentistIdOrName: widget.doctorName.isNotEmpty
            ? widget.doctorName
            : (cleanDoctorId.isNotEmpty ? cleanDoctorId : 'DOCTOR'),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _roomId = _computeEffectiveRoomId();
    _loadMessages();
    _subscribeRealtime();
  }

  @override
  void didUpdateWidget(covariant WhatsAppChatModal oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextRoom = _computeEffectiveRoomId();
    if (nextRoom != _roomId) {
      _stopFallbackChatPolling();
      _teardownRealtimeChannel();
      _roomId = nextRoom;
      _messages = [];
      _isLoading = true;
      _errorBanner = null;
      _loadMessages();
      _subscribeRealtime();
    }
  }

  void _teardownRealtimeChannel() {
    final existing = _realtimeChannel;
    _realtimeChannel = null;
    if (existing != null) {
      try {
        SupabaseService.safeClient?.removeChannel(existing);
      } catch (_) {}
    }
    _chatRealtimeConnected = false;
  }

  bool _isAppActive = true;
  bool _chatRealtimeConnected = false;
  bool _chatRealtimeDisconnected = false;
  bool _isSubscribing = false;
  int _chatSendSeq = 0;

  void _startFallbackChatPolling() {
    if (_chatRealtimeConnected || !_isAppActive) return;
    if (_pollTimer != null && _pollTimer!.isActive) return;
    // Fallback polling ONLY when Realtime is disconnected and the app/tab is active
    _pollTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!mounted || !_isAppActive || _chatRealtimeConnected) return;
      _pollMessages();
    });
  }

  void _stopFallbackChatPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _subscribeRealtime() {
    if (_realtimeChannel != null || _isSubscribing) return;
    _isSubscribing = true;
    try {
      final client = SupabaseService.safeClient;
      if (client == null) {
        _chatRealtimeConnected = false;
        _startFallbackChatPolling();
        return;
      }
      final candidateRooms = ApiService.getCandidateRoomIds(
        _roomId,
        patientName: widget.patientName,
        doctorName: widget.doctorName,
      ).map((e) => e.toUpperCase()).toSet();

      _realtimeChannel = client
          .channel('chat_messages_${_roomId}_${DateTime.now().millisecondsSinceEpoch}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'chat_messages',
            callback: (payload) {
              final rec = payload.newRecord.isNotEmpty ? payload.newRecord : payload.oldRecord;
              final evtRoom = ApiService.normalizeRoomId((rec['room_id'] ?? '').toString()).toUpperCase();
              if (rec.isEmpty ||
                  candidateRooms.contains(evtRoom) ||
                  evtRoom == _roomId.toUpperCase()) {
                _pollMessages();
              }
            },
          )
          .subscribe((status, err) {
            if (status == RealtimeSubscribeStatus.subscribed) {
              final wasDisconnected = _chatRealtimeDisconnected;
              _chatRealtimeConnected = true;
              _chatRealtimeDisconnected = false;
              _stopFallbackChatPolling();
              if (wasDisconnected && mounted) {
                _pollMessages();
              }
            } else if (status == RealtimeSubscribeStatus.channelError ||
                status == RealtimeSubscribeStatus.timedOut ||
                status == RealtimeSubscribeStatus.closed) {
              _chatRealtimeConnected = false;
              _chatRealtimeDisconnected = true;
              debugPrint('⚠️ Chat Realtime channel status: $status ($err)');
              _startFallbackChatPolling();
            }
          });
    } catch (_) {
      _chatRealtimeConnected = false;
      _startFallbackChatPolling();
    } finally {
      _isSubscribing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppActive = true;
      if (mounted) {
        unawaited(_handleAppResumed());
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _isAppActive = false;
      _stopFallbackChatPolling();
    }
  }

  Future<void> _handleAppResumed() async {
    try {
      final session = SessionService().currentSession;
      if (session != null && session.token.trim().isNotEmpty) {
        final roleLower = session.role.trim().toLowerCase();
        final isSubAdmin = roleLower.contains('sub-admin') ||
            roleLower.contains('subadmin') ||
            roleLower.contains('sub_admin') ||
            roleLower.contains('coordinator');
        if (!isSubAdmin) {
          await SessionService().bindRealtimeSession(session);
        }
      }
    } catch (_) {}
    if (!mounted) return;
    if (_realtimeChannel != null) {
      try {
        await SupabaseService.safeClient?.removeChannel(_realtimeChannel!);
      } catch (_) {}
      _realtimeChannel = null;
    }
    _subscribeRealtime();
    await _pollMessages();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    if (_realtimeChannel != null) {
      try {
        SupabaseService.safeClient?.removeChannel(_realtimeChannel!);
      } catch (_) {}
      _realtimeChannel = null;
    }
    _msgController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadMessages() async {
    try {
      final res = await _apiService.fetchChatMessagesWithStatus(
        roomId: _roomId,
        markRead: true,
      );
      final msgs = res['messages'] is List
          ? List<dynamic>.from(res['messages'] as List)
          : <dynamic>[];
      if (!mounted) return;
      if (res['success'] != true) {
        setState(() {
          _isLoading = false;
          _errorBanner = res['message']?.toString() ??
              'Unable to load conversation history.';
        });
        return;
      }
      _syncRoomIdFromMessages(msgs);
      _reconcileMessages(msgs);
      setState(() {
        _isLoading = false;
        _errorBanner = null;
      });
      final uid = _currentUserId;
      if (msgs.any((m) => m is Map && m['read'] != true && m['sender_id']?.toString() != uid)) {
        _apiService.markChatRoomRead(roomId: _roomId, currentUserId: uid);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorBanner = 'Unable to load conversation history.';
        });
      }
    }
  }

  void _syncRoomIdFromMessages(List<dynamic> serverMsgs) {
    if (serverMsgs.isEmpty) return;
    final first = serverMsgs.first;
    if (first is! Map) return;
    final serverRoom = (first['room_id'] ?? '').toString().trim();
    if (serverRoom.isEmpty) return;
    final normServerRoom = ApiService.normalizeRoomId(serverRoom);
    if (normServerRoom != _roomId) {
      _roomId = normServerRoom;
    }
  }

  Future<void> _pollMessages() async {
    try {
      final res = await _apiService.fetchChatMessagesWithStatus(roomId: _roomId);
      if (res['success'] != true || !mounted) return;
      final msgs = res['messages'] is List
          ? List<dynamic>.from(res['messages'] as List)
          : <dynamic>[];
      _syncRoomIdFromMessages(msgs);
      _reconcileMessages(msgs);
      final uid = _currentUserId;
      if (msgs.any((m) => m is Map && m['read'] != true && m['sender_id']?.toString() != uid)) {
        _apiService.markChatRoomRead(roomId: _roomId, currentUserId: uid);
      }
    } catch (_) {}
  }

  void _reconcileMessages(List<dynamic> serverMsgs) {
    if (!mounted) return;

    // Deduplicate server messages strictly by message ID
    final dedupedServer = <dynamic>[];
    final seenIds = <String>{};
    for (final sm in serverMsgs) {
      if (sm is Map) {
        final id = (sm['id'] ?? sm['_id'] ?? '').toString().trim();
        if (id.isNotEmpty && !seenIds.add(id)) continue;
      }
      dedupedServer.add(sm);
    }

    // Retain any pending optimistic messages not yet reflected in serverMsgs
    final unconfirmed = _messages.where((m) {
      if (m is! Map) return false;
      final id = (m['id'] ?? '').toString();
      if (!id.startsWith('temp_')) return false;
      final text = (m['message'] ?? '').toString().trim();
      final mType = (m['type'] ?? '').toString().trim().toLowerCase();
      return !dedupedServer.any((sm) {
        if (sm is! Map) return false;
        final sText = (sm['message'] ?? '').toString().trim();
        if (sText != text) return false;
        final sType = (sm['type'] ?? '').toString().trim().toLowerCase();
        return sType == mType || sType == 'text' || sType.isEmpty;
      });
    }).toList();

    final merged = [...dedupedServer, ...unconfirmed];
    final prevLastId = _messages.isNotEmpty ? (_messages.last['id'] ?? '').toString() : '';
    final nextLastId = merged.isNotEmpty ? (merged.last['id'] ?? '').toString() : '';
    if (merged.length != _messages.length || prevLastId != nextLastId || (dedupedServer.isNotEmpty && _messages.isEmpty)) {
      setState(() {
        _messages = merged;
      });
      _scrollToBottom();
    }
  }

  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 120), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 80,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _handleSend() async {
    final text = _msgController.text.trim();
    if (text.isEmpty || _isSending) return;

    _msgController.clear();

    final currentUserId = _currentUserId;
    final currentUserName = SessionService().currentSession?.name ?? '';

    final effectiveSenderId = _isAdmin
        ? (currentUserId.isNotEmpty ? currentUserId : 'ADMIN')
        : (_isClinic
            ? (currentUserId.isNotEmpty ? currentUserId : (widget.clinicName?.isNotEmpty == true ? widget.clinicName! : 'CLINIC'))
            : (_isDentist
                ? (currentUserId.isNotEmpty ? currentUserId : (widget.doctorId?.isNotEmpty == true ? widget.doctorId! : widget.doctorName))
                : (currentUserId.isNotEmpty ? currentUserId : (widget.patientId?.isNotEmpty == true ? widget.patientId! : widget.patientName))));

    final msgType = _isAdmin ? 'admin' : (_isClinic ? 'clinic' : (_isDentist ? 'doctor' : 'patient'));
    final senderRoleStr = _isAdmin ? 'Admin' : (_isClinic ? 'Clinic' : (_isDentist ? 'Dentist' : 'Patient'));
    final sendNonce = ++_chatSendSeq;
    final clientMessageId = 'cli_${DateTime.now().microsecondsSinceEpoch}_$sendNonce';
    final tempId = 'temp_$clientMessageId';

    final optimisticMsg = {
      'id': tempId,
      'clientMessageId': clientMessageId,
      'room_id': _roomId,
      'sender_id': effectiveSenderId,
      'message': text,
      'type': msgType,
      'sender': {
        'id': effectiveSenderId,
        'name': currentUserName.isNotEmpty ? currentUserName : (_isAdmin ? 'Admin' : (_isClinic ? (widget.clinicName ?? 'Clinic') : (_isDentist ? widget.doctorName : widget.patientName))),
        'role': senderRoleStr,
      },
      'created_at': DateTime.now().toIso8601String(),
      'read': false,
    };

    setState(() {
      _isSending = true;
      _errorBanner = null;
      _messages.add(optimisticMsg);
    });
    _scrollToBottom();

    final preferredReceiverId = (_isDentist || _isClinic)
        ? widget.patientId
        : _resolvePatientReceiverId();

    try {
      var sendRes = await _apiService.sendMessage(
        senderId: effectiveSenderId,
        message: text,
        roomId: _roomId,
        type: msgType,
        senderRole: senderRoleStr,
        receiverId: preferredReceiverId,
        clientMessageId: clientMessageId,
      );

      // If this room belongs to an associated clinic/different participant than widget.doctorId
      // (e.g., Devis Clinic messaging the patient inside an appointment room), retry once without
      // the mismatched explicit receiverId so the backend resolves the authorized participant.
      final firstMsg = (sendRes['message'] ?? '').toString().toLowerCase();
      if (_isPatient &&
          sendRes['success'] != true &&
          preferredReceiverId != null &&
          preferredReceiverId.trim().isNotEmpty &&
          firstMsg.contains('receiver is not a participant')) {
        final fallbackReceiverId = _latestCounterpartParticipantUuid(excludeId: preferredReceiverId);
        sendRes = await _apiService.sendMessage(
          senderId: effectiveSenderId,
          message: text,
          roomId: _roomId,
          type: msgType,
          senderRole: senderRoleStr,
          receiverId: fallbackReceiverId,
          clientMessageId: clientMessageId,
        );
      }

      if (sendRes['success'] != true) {
        if (mounted) {
          setState(() {
            _messages.removeWhere((m) => m is Map && m['id'] == tempId);
            _errorBanner = sendRes['message']?.toString() ?? 'Failed to send message.';
            if (_msgController.text.trim().isEmpty) {
              _msgController.text = text;
            }
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(_errorBanner!),
              backgroundColor: const Color(0xFFFE3434),
            ),
          );
        }
        return;
      }

      // Replace optimistic temp entry immediately with persisted server record to prevent flicker/duplicates
      final hadServerChat = sendRes['chat'] is Map;
      if (hadServerChat && mounted) {
        final serverChat = Map<String, dynamic>.from(sendRes['chat'] as Map);
        final serverRoom = (serverChat['room_id'] ?? '').toString().trim();
        if (serverRoom.isNotEmpty) {
          _roomId = ApiService.normalizeRoomId(serverRoom);
        }
        final serverId = (serverChat['id'] ?? '').toString().trim();
        setState(() {
          // Remove any duplicate copy of the server ID that Realtime may have already inserted
          if (serverId.isNotEmpty) {
            _messages.removeWhere((m) =>
                m is Map &&
                m['id']?.toString().trim() == serverId &&
                m['id'] != tempId);
          }
          final tempIdx = _messages.indexWhere((m) => m is Map && m['id'] == tempId);
          if (tempIdx != -1) {
            _messages[tempIdx] = serverChat;
          } else if (serverId.isEmpty ||
              !_messages.any((m) => m is Map && m['id']?.toString().trim() == serverId)) {
            _messages.add(serverChat);
          }
        });
      }

      // Notify recipient
      final targetRecipientId = (_isDentist || _isClinic)
          ? ((widget.patientId != null && widget.patientId!.isNotEmpty) ? widget.patientId! : _counterpartName)
          : ((widget.doctorId != null && widget.doctorId!.isNotEmpty) ? widget.doctorId! : _counterpartName);
      _problemService.addNotification(
        recipientRole: (_isDentist || _isClinic) ? 'Patient' : 'Dentist',
        recipientId: targetRecipientId,
        title: _isClinic ? '💬 Clinic Reply' : (_isDentist ? '💬 Doctor Reply' : '💬 New Patient Message'),
        message: '${_isClinic ? (widget.clinicName ?? 'Clinic') : (_isDentist ? widget.doctorName : widget.patientName)}: "$text"',
      );

      // Only re-fetch immediately when the send response did not return the persisted message row
      if (!hadServerChat) {
        final updated = await _apiService.fetchChatMessagesWithStatus(roomId: _roomId);
        if (mounted && updated['success'] == true && updated['messages'] is List) {
          _reconcileMessages(List<dynamic>.from(updated['messages'] as List));
        }
      }
    } catch (e) {
      debugPrint('Error sending message: $e');
      if (mounted) {
        setState(() {
          _messages.removeWhere((m) => m['id'] == tempId);
          _errorBanner = 'Connection error while sending message. Please try again.';
          if (_msgController.text.trim().isEmpty) {
            _msgController.text = text;
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isPatient) {
      return PatientLocaleScope(
        child: Builder(builder: (ctx) => _buildChatModal(ctx)),
      );
    }
    return _buildChatModal(context);
  }

  Widget _buildChatModal(BuildContext context) {
    final avatarLetter = _counterpartName.replaceAll('Dr. ', '').replaceAll('Dr.', '').trim();
    final letter = avatarLetter.isNotEmpty ? avatarLetter[0].toUpperCase() : 'U';

    final mq = MediaQuery.of(context);
    final kbBottom = mq.viewInsets.bottom;
    return Container(
      margin: EdgeInsets.only(bottom: kbBottom),
      height: (mq.size.height - kbBottom).clamp(320.0, mq.size.height * 0.9),
      decoration: const BoxDecoration(
        color: Color(0xFFF1F5F9), // Authentic WhatsApp Doodle Beige
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        children: [
          // 🟢 Authentic WhatsApp Teal Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: const BoxDecoration(
              color: Color(0xFF012A58), // Authentic WhatsApp Teal
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: SafeArea(
              bottom: false,
              child: Row(
                children: [
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 22),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 8),
                  Stack(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: Colors.white.withValues(alpha: 0.2),
                        child: Text(
                          letter,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                      ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: const Color(0xFFFE3434),
                            shape: BoxShape.circle,
                            border: Border.all(color: const Color(0xFF012A58), width: 1.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _counterpartName,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.white),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          _isDentist
                              ? 'Patient Consultation'
                              : (_isAdmin
                                  ? 'Patient: ${widget.patientName} • Doctor: ${widget.doctorName}'
                                  : 'Attending Doctor • ${widget.patientName}'),
                          style: const TextStyle(fontSize: 11, color: Color(0xFFCBD5E1), fontWeight: FontWeight.w500),
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (_resolvedClinicPhone.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Row(
                              children: [
                                const Icon(Icons.phone_outlined, size: 11, color: Color(0xFF86EFAC)),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    'Clinic Contact: $_resolvedClinicPhone',
                                    key: const Key('whatsapp_chat_clinic_phone'),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Color(0xFF86EFAC),
                                      fontWeight: FontWeight.w700,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (_isAdmin) ...[
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      icon: const Icon(Icons.delete_outline_rounded, color: Colors.white, size: 20),
                      tooltip: _tr('clear_chat_history', 'Clear Chat History'),
                      onPressed: () {
                        showDialog(
                          context: context,
                          builder: (confirmCtx) => AlertDialog(
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                            title: Row(
                              children: [
                                const Icon(Icons.delete_forever_rounded, color: Color(0xFFFE3434)),
                                const SizedBox(width: 8),
                                Text(_tr('clear_chat_history', 'Clear Chat History?'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                              ],
                            ),
                            content: Text(_tr('clear_chat_confirm', 'This will permanently delete all messages in this conversation. Are you sure?')),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(confirmCtx), child: Text(_tr('cancel', 'Cancel'))),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFE3434), foregroundColor: Colors.white),
                                onPressed: () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  Navigator.pop(confirmCtx);
                                  final ok = await _apiService.clearChatMessages(roomId: _roomId);
                                  if (ok && mounted) {
                                    setState(() => _messages = []);
                                    messenger.showSnackBar(
                                      SnackBar(content: Text(_tr('chat_cleared_msg', '🗑️ Chat history cleared!')), backgroundColor: const Color(0xFF012A58)),
                                    );
                                  }
                                },
                                child: Text(_tr('clear_chat', 'Clear Chat'), style: const TextStyle(fontWeight: FontWeight.bold)),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ),

          if (_errorBanner != null)
            Container(
              key: const Key('whatsapp_chat_error_banner'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: const Color(0xFFFEE2E2),
              child: Row(
                children: [
                  const Icon(Icons.error_outline_rounded, size: 16, color: Color(0xFFB91C1C)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _errorBanner!,
                      style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C), fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 2,
                    ),
                  ),
                  TextButton(
                    key: const Key('whatsapp_chat_retry_btn'),
                    onPressed: _isLoading
                        ? null
                        : () {
                            setState(() => _isLoading = true);
                            _loadMessages();
                          },
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFFB91C1C),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      minimumSize: const Size(0, 28),
                    ),
                    child: const Text(
                      'Retry',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),

          // 💬 Live Chat Thread Area
          Expanded(
            child: _isLoading && _messages.isEmpty
                ? const Center(child: CircularProgressIndicator(color: Color(0xFF012A58)))
                : _messages.isEmpty
                    ? Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0x14FE3434),
                            borderRadius: BorderRadius.circular(10),
                            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4)],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.lock_rounded, size: 14, color: Color(0xFFFE3434)),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(_tr('messages_encrypted', 'Messages are end-to-end encrypted.'),
                                  style: const TextStyle(fontSize: 11, color: Color(0xFFFE3434), fontWeight: FontWeight.w500),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        itemCount: _messages.length,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        itemBuilder: (itemCtx, index) {
                          final m = _messages[index];
                          final text = (m['message'] ?? '').toString();
                          final mType = (m['type'] ?? '').toString();
                          final msgId = (m['id'] ?? m['_id'] ?? '').toString();
                          final senderObj = m['sender'] is Map ? m['sender'] : {};
                          final senderRole = (senderObj['role'] ?? '').toString();
                          final senderName = (senderObj['name'] ?? m['sender_id'] ?? '').toString();

                          final createdAt = m['created_at'] != null ? DateTime.tryParse(m['created_at'].toString())?.toLocal() : null;
                          const monthAbbr = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
                          final String timeStr = createdAt != null
                              ? '${createdAt.day} ${monthAbbr[(createdAt.month - 1).clamp(0, 11)]}, ${createdAt.hour > 12 ? createdAt.hour - 12 : (createdAt.hour == 0 ? 12 : createdAt.hour)}:${createdAt.minute.toString().padLeft(2, '0')} ${createdAt.hour >= 12 ? 'PM' : 'AM'}'
                              : 'Just now';

                          final displaySenderName = (senderObj['name'] ?? '').toString().trim().isNotEmpty
                              ? senderObj['name'].toString().trim()
                              : (mType == 'doctor'
                                  ? widget.doctorName
                                  : (mType == 'admin' ? 'Admin' : widget.patientName));

                          // Is this message sent by the current user?
                          final senderRoleLower = senderRole.trim().toLowerCase();
                          final senderIdStr = (m['sender_id'] ?? '').toString().trim();
                          final bool isSentByMe = (_currentUserId.isNotEmpty && senderIdStr == _currentUserId)
                              ? true
                              : _isAdmin
                                  ? (mType == 'admin' || senderRoleLower.contains('admin'))
                                  : (_isClinic
                                      ? (mType == 'clinic' || senderRoleLower.contains('clinic'))
                                      : (_isDentist
                                          ? (mType == 'doctor' || senderRoleLower == 'dentist' || senderRoleLower == 'doctor' || senderName.contains(widget.doctorName) || (widget.doctorId != null && senderName.contains(widget.doctorId!)))
                                          : (mType == 'patient' || senderRoleLower == 'patient' || senderName.contains(widget.patientName) || (widget.patientId != null && senderName.contains(widget.patientId!)))));

                          final bool isRead = m['read'] == true;

                          return Align(
                            alignment: isSentByMe ? Alignment.centerRight : Alignment.centerLeft,
                            child: GestureDetector(
                              onLongPress: !_isAdmin
                                  ? null
                                  : () {
                                      showModalBottomSheet(
                                        context: context,
                                        useSafeArea: true,
                                        builder: (bCtx) => SafeArea(
                                          top: false,
                                          child: Container(
                                            padding: const EdgeInsets.all(16),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                ListTile(
                                                  leading: const Icon(Icons.delete_outline, color: Color(0xFFFE3434)),
                                                  title: Text(_tr('delete_message', 'Delete Message')),
                                                  onTap: () async {
                                                    Navigator.pop(bCtx);
                                                    final ok = await _apiService.clearChatMessages(roomId: _roomId, messageId: msgId);
                                                    if (ok && mounted) {
                                                      setState(() {
                                                        _messages.removeAt(index);
                                                      });
                                                    }
                                                  },
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                              child: Container(
                                margin: const EdgeInsets.symmetric(vertical: 3),
                                padding: const EdgeInsets.fromLTRB(12, 8, 10, 6),
                                constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.76),
                                decoration: BoxDecoration(
                                  color: isSentByMe ? const Color(0x14012A58) : Colors.white,
                                  borderRadius: BorderRadius.circular(12).copyWith(
                                    topRight: isSentByMe ? const Radius.circular(2) : const Radius.circular(12),
                                    topLeft: isSentByMe ? const Radius.circular(12) : const Radius.circular(2),
                                  ),
                                  boxShadow: [
                                    BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 3, offset: const Offset(0, 1)),
                                  ],
                                ),
                                child: Column(
                                  crossAxisAlignment: isSentByMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (!isSentByMe && displaySenderName.isNotEmpty) ...[
                                      Text(
                                        displaySenderName,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF012A58),
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 2),
                                    ],
                                    Wrap(
                                      alignment: WrapAlignment.end,
                                      crossAxisAlignment: WrapCrossAlignment.end,
                                      children: [
                                        Text(
                                          text,
                                          style: const TextStyle(fontSize: 14, color: Color(0xFF0F172A), height: 1.3),
                                        ),
                                        const SizedBox(width: 8),
                                        Padding(
                                          padding: const EdgeInsets.only(top: 4),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                timeStr,
                                                style: const TextStyle(fontSize: 10, color: Color(0xFF475569)),
                                              ),
                                              if (isSentByMe) ...[
                                                const SizedBox(width: 3),
                                                Icon(
                                                  Icons.done_all_rounded,
                                                  size: 14,
                                                  color: isRead ? const Color(0xFF0284C7) : const Color(0xFF64748B),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),

          // 🟢 Bottom WhatsApp Input Bar
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              color: const Color(0xFFF1F5F9),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: TextField(
                        controller: _msgController,
                        style: const TextStyle(fontSize: 14, color: Color(0xFF0F172A)),
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _handleSend(),
                        decoration: InputDecoration(
                          hintText: _tr('message_hint', 'Message'),
                          hintStyle: const TextStyle(fontSize: 14, color: Color(0xFF94A3B8)),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: const Color(0xFF012A58),
                    child: IconButton(
                      key: const Key('whatsapp_chat_send_btn'),
                      icon: _isSending
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.send_rounded, color: Colors.white, size: 18),
                      onPressed: _isSending ? null : _handleSend,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
