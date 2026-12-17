import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/supabase_config.dart';
import '../network/security_trace_http_client.dart';
import 'device_session_info_stub.dart'
    if (dart.library.js_interop) 'device_session_info_web.dart';

/// Tracks live Admin Dashboard sessions per school and device:
/// - Records exact Windows desktop hostname (via Talim Desktop host) or browser metadata
/// - Sends periodic heartbeats + inactivity transitions (idle after 3 min or app hidden)
/// - Listens via Supabase Realtime for instant remote logout
class AdminSessionService {
  AdminSessionService._();
  static final AdminSessionService instance = AdminSessionService._();

  static const _prefSessionIdKey = 'talim_admin_session_id';
  static const _prefSessionUserIdKey = 'talim_admin_session_user_id';
  static const Duration idleThreshold = Duration(minutes: 3);
  static const Duration heartbeatInterval = Duration(seconds: 25);

  String? _activeSessionId;
  Timer? _heartbeatTimer;
  RealtimeChannel? _sessionChannel;
  DateTime _lastInteractionAt = DateTime.now();
  bool _isIdle = false;
  bool _disposed = false;
  void Function(String reason)? _onRevoked;
  Future<void>? _inFlightRegister;

  String? get activeSessionId => _activeSessionId;
  bool get isIdle => _isIdle;

  /// Records a pointer, keyboard, or navigation interaction from the user.
  void recordUserActivity() {
    _lastInteractionAt = DateTime.now();
    if (_isIdle && _activeSessionId != null) {
      _isIdle = false;
      unawaited(sendHeartbeat(forceActive: true));
    }
  }

  /// Registers (or resumes) the current device login in `public.admin_sessions`.
  Future<bool> ensureRegistered({
    required SupabaseClient client,
    bool forceNewSession = false,
    void Function(String reason)? onRevoked,
  }) async {
    _onRevoked = onRevoked ?? _onRevoked;
    if (forceNewSession) {
      _inFlightRegister = null;
    }
    final pending = _inFlightRegister;
    if (pending != null) {
      await pending;
      return _activeSessionId != null;
    }

    final future = _performRegister(
      client: client,
      forceNewSession: forceNewSession,
    ).whenComplete(() {
      _inFlightRegister = null;
    });
    _inFlightRegister = future;
    await future;
    return _activeSessionId != null;
  }

  Future<void> _performRegister({
    required SupabaseClient client,
    required bool forceNewSession,
  }) async {
    final user = client.auth.currentUser;
    final session = client.auth.currentSession;
    if (user == null || session == null) return;

    _disposed = false;
    _lastInteractionAt = DateTime.now();
    _isIdle = false;

    String? candidateId;
    String? fingerprint;
    try {
      final prefs = await SharedPreferences.getInstance();
      fingerprint = prefs.getString('pythaone_device_fingerprint');
      if (!forceNewSession) {
        final storedUser = prefs.getString(_prefSessionUserIdKey);
        if (storedUser == user.id) {
          candidateId = prefs.getString(_prefSessionIdKey);
        }
      }
      if (candidateId == null || candidateId.isEmpty) {
        candidateId = SecurityTraceHttpClient.generateTraceId();
      }
    } catch (_) {
      candidateId ??= SecurityTraceHttpClient.generateTraceId();
    }

    final deviceInfo = readDeviceRuntimeInfo();

    try {
      final res = await client.rpc(
        'register_admin_session',
        params: {
          'p_session_id': candidateId,
          'p_desktop_name': deviceInfo.desktopName,
          'p_windows_user': deviceInfo.windowsUser,
          'p_device_label': deviceInfo.deviceLabel,
          'p_app_mode': deviceInfo.appMode,
          'p_app_surface': 'school_admin',
          'p_os_name': deviceInfo.osName,
          'p_browser_name': deviceInfo.browserName,
          'p_device_fingerprint': fingerprint,
        },
      );

      if (res is Map) {
        if (res['is_revoked'] == true || res['status'] == 'revoked') {
          final reason = res['reason']?.toString() ??
              'Votre session sur cet appareil a été déconnectée à distance par un administrateur.';
          await clearLocalState();
          _onRevoked?.call(reason);
          return;
        }

        final returnedId = res['session_id']?.toString();
        if (returnedId != null && returnedId.isNotEmpty) {
          _activeSessionId = returnedId;
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(_prefSessionIdKey, returnedId);
            await prefs.setString(_prefSessionUserIdKey, user.id);
          } catch (_) {}

          _syncWebBeacon(client, returnedId);
          _subscribeRealtime(client, returnedId);
          _startHeartbeatLoop(client);
        }
      }
    } catch (e) {
      debugPrint('AdminSessionService.register error: $e');
    }
  }

  void _syncWebBeacon(SupabaseClient client, String sessionId) {
    final token = client.auth.currentSession?.accessToken;
    configureWebSessionLifecycleBeacon(
      url: SupabaseConfig.url,
      anonKey: SupabaseConfig.anonKey,
      accessToken: token,
      sessionId: sessionId,
    );
  }

  void _subscribeRealtime(SupabaseClient client, String sessionId) {
    try {
      _sessionChannel?.unsubscribe();
    } catch (_) {}
    _sessionChannel = client
        .channel('admin_session_watch_$sessionId')
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'admin_sessions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: sessionId,
          ),
          callback: (payload) {
            final row = payload.newRecord;
            final revoked = row['is_revoked'] == true ||
                row['status']?.toString() == 'revoked';
            if (revoked) {
              final reason = row['revocation_reason']?.toString() ??
                  'Votre session sur cet appareil a été déconnectée à distance par un administrateur.';
              unawaited(_handleRemoteRevocation(reason));
            }
          },
        )
        .subscribe();
  }

  void _startHeartbeatLoop(SupabaseClient client) {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(heartbeatInterval, (_) {
      if (_disposed) return;
      unawaited(sendHeartbeat(client: client));
    });
  }

  Future<void> _handleRemoteRevocation(String reason) async {
    await clearLocalState();
    _onRevoked?.call(reason);
  }

  /// Sends a live heartbeat and reports whether the user is currently active or idle.
  Future<void> sendHeartbeat({
    SupabaseClient? client,
    bool forceActive = false,
  }) async {
    final supa = client ?? _safeClient();
    final sessionId = _activeSessionId;
    if (supa == null || sessionId == null || _disposed) return;
    if (supa.auth.currentSession == null) return;

    final now = DateTime.now();
    final idleNow = !forceActive && now.difference(_lastInteractionAt) >= idleThreshold;
    _isIdle = idleNow;
    _syncWebBeacon(supa, sessionId);

    final deviceInfo = readDeviceRuntimeInfo();
    try {
      final res = await supa.rpc(
        'heartbeat_admin_session',
        params: {
          'p_session_id': sessionId,
          'p_is_idle': idleNow,
          'p_desktop_name': deviceInfo.desktopName,
          'p_windows_user': deviceInfo.windowsUser,
          'p_device_label': deviceInfo.deviceLabel,
          'p_app_mode': deviceInfo.appMode,
          'p_os_name': deviceInfo.osName,
          'p_browser_name': deviceInfo.browserName,
        },
      );

      if (res is Map && (res['is_revoked'] == true || res['status'] == 'revoked')) {
        final reason = res['reason']?.toString() ??
            'Votre session sur cet appareil a été déconnectée à distance par un administrateur.';
        await _handleRemoteRevocation(reason);
      } else if (res is Map && res['status'] == 'missing') {
        // Re-register cleanly if session row is missing
        await ensureRegistered(client: supa);
      }
    } catch (_) {}
  }

  Future<void> onLifecycleChanged({
    required bool hidden,
    SupabaseClient? client,
  }) async {
    final supa = client ?? _safeClient();
    final sessionId = _activeSessionId;
    if (supa == null || sessionId == null || supa.auth.currentSession == null) {
      return;
    }
    if (hidden) {
      _isIdle = true;
      try {
        await supa.rpc(
          'mark_admin_session_inactive',
          params: {
            'p_session_id': sessionId,
            'p_reason': 'tab_hidden',
          },
        );
      } catch (_) {}
    } else {
      _lastInteractionAt = DateTime.now();
      _isIdle = false;
      await sendHeartbeat(client: supa, forceActive: true);
    }
  }

  /// Ends the session cleanly in DB when user signs out manually.
  Future<void> endSession(SupabaseClient client) async {
    final sessionId = _activeSessionId;
    await clearLocalState();
    if (sessionId == null || client.auth.currentSession == null) return;
    try {
      await client.rpc(
        'end_admin_session',
        params: {
          'p_session_id': sessionId,
          'p_reason': 'user_logout',
        },
      );
    } catch (_) {}
  }

  Future<void> clearLocalState() async {
    _disposed = true;
    _activeSessionId = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    try {
      await _sessionChannel?.unsubscribe();
    } catch (_) {}
    _sessionChannel = null;
    configureWebSessionLifecycleBeacon();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefSessionIdKey);
      await prefs.remove(_prefSessionUserIdKey);
    } catch (_) {}
  }

  SupabaseClient? _safeClient() {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }
}
