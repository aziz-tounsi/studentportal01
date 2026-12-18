import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/config/school_context.dart';
import '../../core/services/admin_session_service.dart';
import '../../core/utils/error_messages.dart';
import '../../data/models/user_model.dart';
import '../../data/services/backup_service.dart';
import '../../data/services/school_data_seeder.dart';

final authProvider = NotifierProvider<AuthNotifier, AdminAuthState>(AuthNotifier.new);

typedef AuthTenantKey = ({bool isAuthenticated, String? userId, String? schoolId, int dataEpoch});

/// Tenant identity key watched by school-scoped providers so switching accounts,
/// switching schools, or restoring a backup automatically rebuilds cached state.
final authTenantProvider = Provider<AuthTenantKey>((ref) {
  return ref.watch(
    authProvider.select(
      (s) => (
        isAuthenticated: s.isAuthenticated,
        userId: s.user?.id,
        schoolId: s.user?.schoolId,
        dataEpoch: s.dataEpoch,
      ),
    ),
  );
});

class AdminAuthState {
  final bool isLoading;
  final bool isAuthenticated;
  final bool isLoggingOut;
  final UserModel? user;
  final String? errorMessage;
  final bool accessDenied;
  final String? schoolSubscriptionStatus;
  final bool schoolIsActive;
  final bool accessVerified;
  final int dataEpoch;

  bool get isSchoolSuspended =>
      !schoolIsActive ||
      schoolSubscriptionStatus == 'suspended' ||
      schoolSubscriptionStatus == 'cancelled';

  AdminAuthState({
    this.isLoading = false,
    this.isAuthenticated = false,
    this.isLoggingOut = false,
    this.user,
    this.errorMessage,
    this.accessDenied = false,
    this.schoolSubscriptionStatus,
    this.schoolIsActive = true,
    this.accessVerified = false,
    this.dataEpoch = 0,
  });

  AdminAuthState copyWith({
    bool? isLoading,
    bool? isAuthenticated,
    bool? isLoggingOut,
    UserModel? user,
    bool clearUser = false,
    String? errorMessage,
    bool? accessDenied,
    String? schoolSubscriptionStatus,
    bool? schoolIsActive,
    bool? accessVerified,
    int? dataEpoch,
  }) {
    return AdminAuthState(
      isLoading: isLoading ?? this.isLoading,
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      isLoggingOut: isLoggingOut ?? this.isLoggingOut,
      user: clearUser ? null : (user ?? this.user),
      errorMessage: errorMessage,
      accessDenied: accessDenied ?? this.accessDenied,
      schoolSubscriptionStatus:
          schoolSubscriptionStatus ?? this.schoolSubscriptionStatus,
      schoolIsActive: schoolIsActive ?? this.schoolIsActive,
      accessVerified: accessVerified ?? this.accessVerified,
      dataEpoch: dataEpoch ?? this.dataEpoch,
    );
  }
}

class AuthNotifier extends Notifier<AdminAuthState> {
  static const _cacheUserIdKey = 'admin_cached_user_id';
  static const _cacheSchoolIdKey = 'admin_cached_school_id';
  static const _cacheRoleKey = 'admin_cached_role';
  static const _cacheSchoolSuspendedKey = 'admin_cached_school_suspended';

  @override
  AdminAuthState build() {
    final hasSession = _supabase.auth.currentSession != null;
    ref.onDispose(_disposeWatchers);
    Future.microtask(_init);
    return AdminAuthState(
      isLoading: hasSession,
      accessVerified: !hasSession,
    );
  }

  SupabaseClient get _supabase => Supabase.instance.client;
  StreamSubscription<AuthState>? _authSub;
  RealtimeChannel? _schoolChannel;
  RealtimeChannel? _subChannel;
  RealtimeChannel? _userChannel;
  Timer? _statusPollTimer;
  AppLifecycleListener? _lifecycleListener;
  String? _subscribedSchoolId;
  String? _subscribedUserId;
  String? _cachedSchoolId;
  Future<void>? _loadUserDataFuture;
  Future<bool>? _checkStatusFuture;
  DateTime? _lastRevocationVerifyAt;
  DateTime? _lastBackupScheduleCheckAt;
  String? _pendingAuthError;
  bool _pendingAccessDenied = false;
  bool _forceNewTrackedSession = false;
  int _authEpoch = 0;

  void _maybeRunDueBackup(String? schoolId) {
    if (schoolId == null || schoolId.isEmpty) return;
    final now = DateTime.now();
    if (_lastBackupScheduleCheckAt != null &&
        now.difference(_lastBackupScheduleCheckAt!) < const Duration(minutes: 15)) {
      return;
    }
    _lastBackupScheduleCheckAt = now;
    unawaited(BackupService.checkAndRunScheduledBackup(schoolId));
  }

  /// Forces school-scoped Riverpod providers to reload (e.g. after full DB restore).
  void bumpDataEpoch() {
    state = state.copyWith(dataEpoch: state.dataEpoch + 1);
  }

  void _disposeWatchers() {
    _authEpoch++;
    _authSub?.cancel();
    _authSub = null;
    _statusPollTimer?.cancel();
    _statusPollTimer = null;
    _lifecycleListener?.dispose();
    _lifecycleListener = null;
    _unsubscribeRealtime();
    unawaited(AdminSessionService.instance.clearLocalState());
  }

  void _unsubscribeRealtime() {
    _subscribedSchoolId = null;
    _subscribedUserId = null;
    _schoolChannel?.unsubscribe();
    _schoolChannel = null;
    _subChannel?.unsubscribe();
    _subChannel = null;
    _userChannel?.unsubscribe();
    _userChannel = null;
  }

  Future<void> _init() async {
    await _restoreCachedSuspensionLock();

    _lifecycleListener ??= AppLifecycleListener(
      onResume: () {
        if (_supabase.auth.currentSession != null) {
          unawaited(AdminSessionService.instance.onLifecycleChanged(hidden: false, client: _supabase));
          unawaited(checkSchoolStatus());
        }
      },
      onHide: () {
        if (_supabase.auth.currentSession != null) {
          unawaited(AdminSessionService.instance.onLifecycleChanged(hidden: true, client: _supabase));
        }
      },
      onPause: () {
        if (_supabase.auth.currentSession != null) {
          unawaited(AdminSessionService.instance.onLifecycleChanged(hidden: true, client: _supabase));
        }
      },
    );

    _statusPollTimer?.cancel();
    _statusPollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (_supabase.auth.currentSession != null && !state.isLoading) {
        unawaited(checkSchoolStatus());
      }
    });

    await _authSub?.cancel();
    _authSub = _supabase.auth.onAuthStateChange.listen((data) {
      final event = data.event;
      final session = data.session;
      if (event == AuthChangeEvent.initialSession) {
        if (session != null) {
          _loadUserData();
        } else {
          state = AdminAuthState(isLoading: false, accessVerified: true);
        }
      } else if (event == AuthChangeEvent.signedIn) {
        if (state.isAuthenticated &&
            state.user?.id == session?.user.id &&
            state.accessVerified) {
          return;
        }
        _loadUserData();
      } else if (event == AuthChangeEvent.tokenRefreshed) {
        if (session != null) {
          unawaited(checkSchoolStatus());
        }
      } else if (event == AuthChangeEvent.signedOut) {
        if (_supabase.auth.currentSession != null) return;
        _authEpoch++;
        _loadUserDataFuture = null;
        _checkStatusFuture = null;
        _unsubscribeRealtime();
        unawaited(AdminSessionService.instance.clearLocalState());
        _cachedSchoolId = null;
        SchoolContext.clearCache();
        SchoolDataSeeder.clearCache();
        unawaited(SharedPreferences.getInstance().then((p) => p.clear()).catchError((_) => false));
        final err = _pendingAuthError;
        final denied = _pendingAccessDenied;
        _pendingAuthError = null;
        _pendingAccessDenied = false;
        state = AdminAuthState(
          errorMessage: err,
          accessDenied: denied,
          accessVerified: true,
          isLoggingOut: false,
          dataEpoch: _authEpoch,
        );
      }
    });

    if (_supabase.auth.currentSession != null) {
      unawaited(_loadUserData());
    }
  }

  Future<void> _restoreCachedSuspensionLock() async {
    final epoch = _authEpoch;
    final session = _supabase.auth.currentSession;
    if (session == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (epoch != _authEpoch || _supabase.auth.currentSession?.user.id != session.user.id) {
        return;
      }
      final cachedUserId = prefs.getString(_cacheUserIdKey);
      if (cachedUserId != session.user.id) return;
      final cachedSuspended = prefs.getBool(_cacheSchoolSuspendedKey) ?? false;
      _cachedSchoolId = prefs.getString(_cacheSchoolIdKey);
      if (cachedSuspended) {
        state = state.copyWith(
          isLoading: false,
          isAuthenticated: true,
          schoolIsActive: false,
          schoolSubscriptionStatus: 'suspended',
          accessVerified: true,
        );
      }
    } catch (_) {}
  }

  Future<void> _persistAccessCache({
    required String userId,
    String? schoolId,
    String? role,
    required bool schoolSuspended,
  }) async {
    if (schoolId != null && schoolId.isNotEmpty) {
      _cachedSchoolId = schoolId;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheUserIdKey, userId);
      if (schoolId != null && schoolId.isNotEmpty) {
        await prefs.setString(_cacheSchoolIdKey, schoolId);
      }
      if (role != null && role.isNotEmpty) {
        await prefs.setString(_cacheRoleKey, role);
      }
      await prefs.setBool(_cacheSchoolSuspendedKey, schoolSuspended);
    } catch (_) {}
  }

  void _subscribeToSchoolChanges(String schoolId, {String? userId}) {
    final uid = userId ?? _supabase.auth.currentUser?.id;
    if (_subscribedSchoolId == schoolId &&
        _subscribedUserId == uid &&
        _schoolChannel != null &&
        _subChannel != null &&
        (uid == null || _userChannel != null)) {
      return;
    }

    _unsubscribeRealtime();
    _subscribedSchoolId = schoolId;
    _subscribedUserId = uid;

    _schoolChannel = _supabase
        .channel('admin_school_changes_$schoolId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'schools',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: schoolId,
          ),
          callback: (payload) {
            final newSchool = payload.newRecord;
            final bool isActive = (newSchool['is_active'] as bool?) ?? true;
            final String? status = newSchool['status']?.toString();
            final bool isSuspended =
                !isActive || status == 'suspended' || status == 'inactive';
            if (isSuspended) {
              state = state.copyWith(
                schoolIsActive: false,
                schoolSubscriptionStatus: 'suspended',
                accessVerified: true,
              );
              if (uid != null) {
                unawaited(_persistAccessCache(
                  userId: uid,
                  schoolId: schoolId,
                  role: state.user?.role,
                  schoolSuspended: true,
                ));
              }
            } else {
              unawaited(checkSchoolStatus());
            }
          },
        )
        .subscribe();

    _subChannel = _supabase
        .channel('admin_school_sub_changes_$schoolId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'school_subscriptions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'school_id',
            value: schoolId,
          ),
          callback: (payload) {
            final newSub = payload.newRecord;
            final status = newSub['status']?.toString() ?? 'active';
            final bool isSuspended =
                status == 'suspended' || status == 'cancelled';
            if (isSuspended) {
              state = state.copyWith(
                schoolSubscriptionStatus: status,
                schoolIsActive: false,
                accessVerified: true,
              );
              if (uid != null) {
                unawaited(_persistAccessCache(
                  userId: uid,
                  schoolId: schoolId,
                  role: state.user?.role,
                  schoolSuspended: true,
                ));
              }
            } else {
              unawaited(checkSchoolStatus());
            }
          },
        )
        .subscribe();

    if (uid != null) {
      _userChannel = _supabase
          .channel('admin_user_changes_$uid')
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'users',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'id',
              value: uid,
            ),
            callback: (payload) {
              final newUser = payload.newRecord;
              final bool isActive = (newUser['is_active'] as bool?) ?? true;
              if (!isActive) {
                unawaited(_signOutWithMessage(
                  'Ce compte administrateur est suspendu.',
                  accessDenied: true,
                ));
              } else {
                unawaited(checkSchoolStatus());
              }
            },
          )
          .subscribe();
    }
  }

  Future<void> _loadUserData() {
    final existing = _loadUserDataFuture;
    if (existing != null) return existing;
    final future = _performLoadUserData().whenComplete(() {
      _loadUserDataFuture = null;
    });
    _loadUserDataFuture = future;
    return future;
  }

  Future<void> _clearLocalAuthCaches() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cacheSchoolSuspendedKey);
      await prefs.remove(_cacheUserIdKey);
      await prefs.remove(_cacheSchoolIdKey);
      await prefs.remove(_cacheRoleKey);
    } catch (_) {}
  }

  Future<void> _signOutWithMessage(String message, {bool accessDenied = false}) async {
    _authEpoch++;
    _loadUserDataFuture = null;
    _checkStatusFuture = null;
    _pendingAuthError = message;
    _pendingAccessDenied = accessDenied;
    _unsubscribeRealtime();
    await AdminSessionService.instance.clearLocalState();
    _cachedSchoolId = null;
    SchoolContext.clearCache();
    SchoolDataSeeder.clearCache();
    try {
      await _supabase.auth.signOut(scope: SignOutScope.local);
    } catch (_) {}
    await _clearLocalAuthCaches();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    } catch (_) {}
    _pendingAuthError = null;
    _pendingAccessDenied = false;
    state = AdminAuthState(
      isLoading: false,
      isAuthenticated: false,
      isLoggingOut: false,
      accessDenied: accessDenied,
      errorMessage: message,
      accessVerified: true,
      dataEpoch: _authEpoch,
    );
  }

  Future<
      ({
        bool schoolIsActive,
        String? subStatus,
        String? resolvedSchoolId,
        bool userSuspended,
        bool sessionRevoked,
        String? revocationReason,
        bool anyCheckSucceeded,
      })> _evaluateSchoolAccess(String? hintSchoolId) async {
    bool schoolIsActive = true;
    String? subStatus = 'active';
    String? resolvedSchoolId = hintSchoolId ?? _cachedSchoolId;
    bool userSuspended = false;
    bool anyCheckSucceeded = false;

    // Tier 1: Authoritative check_user_access_status RPC (exempt from pre-request guard)
    try {
      final accessCheck = await _supabase.rpc('check_user_access_status');
      if (accessCheck is Map) {
        anyCheckSucceeded = true;
        final rpcSchoolId = accessCheck['school_id']?.toString();
        if (rpcSchoolId != null && rpcSchoolId.isNotEmpty) {
          resolvedSchoolId = rpcSchoolId;
        }
        final isLocked = accessCheck['is_locked'] == true;
        final reason = accessCheck['reason']?.toString();
        if (isLocked && reason == 'session_revoked') {
          return (
            schoolIsActive: true,
            subStatus: 'active',
            resolvedSchoolId: resolvedSchoolId,
            userSuspended: false,
            sessionRevoked: true,
            revocationReason: accessCheck['revocation_reason']?.toString(),
            anyCheckSucceeded: true,
          );
        } else if (isLocked && reason == 'user_suspended') {
          userSuspended = true;
        } else if (isLocked && reason == 'school_suspended') {
          schoolIsActive = false;
          subStatus = 'suspended';
        }
      }
    } catch (_) {}

    if (userSuspended) {
      return (
        schoolIsActive: false,
        subStatus: 'suspended',
        resolvedSchoolId: resolvedSchoolId,
        userSuspended: true,
        sessionRevoked: false,
        revocationReason: null,
        anyCheckSucceeded: true,
      );
    }

    if (resolvedSchoolId != null && resolvedSchoolId.isNotEmpty) {
      // Tier 2: Authoritative check_school_active_status RPC (exempt from pre-request guard)
      try {
        final schoolCheck = await _supabase.rpc(
          'check_school_active_status',
          params: {'p_school_id': resolvedSchoolId},
        );
        if (schoolCheck is Map) {
          anyCheckSucceeded = true;
          final isSuspended = schoolCheck['is_suspended'] == true;
          final rpcSubStatus = schoolCheck['sub_status']?.toString();
          if (isSuspended) {
            schoolIsActive = false;
            subStatus = rpcSubStatus == 'cancelled' ? 'cancelled' : 'suspended';
          } else if (rpcSubStatus != null && rpcSubStatus.isNotEmpty) {
            subStatus = rpcSubStatus;
          }
        }
      } catch (_) {}

      // Tier 3: Direct schools query (succeeds when school is active; PT401 when suspended)
      try {
        final schoolRow = await _supabase
            .from('schools')
            .select('id, is_active')
            .eq('id', resolvedSchoolId)
            .maybeSingle();
        anyCheckSucceeded = true;
        if (schoolRow != null) {
          final bool act = (schoolRow['is_active'] as bool?) ?? true;
          if (!act) {
            schoolIsActive = false;
            subStatus = 'suspended';
          }
        } else {
          schoolIsActive = false;
          subStatus = 'suspended';
        }
      } catch (_) {}

      // Tier 4: Direct subscription check
      try {
        final subRow = await _supabase
            .from('school_subscriptions')
            .select('status')
            .eq('school_id', resolvedSchoolId)
            .order('created_at', ascending: false)
            .limit(1)
            .maybeSingle();
        anyCheckSucceeded = true;
        if (subRow != null) {
          final st = subRow['status']?.toString();
          if (st == 'suspended' || st == 'cancelled') {
            subStatus = st;
            schoolIsActive = false;
          } else if (schoolIsActive && st != null) {
            subStatus = st;
          }
        }
      } catch (_) {}
    }

    return (
      schoolIsActive: schoolIsActive,
      subStatus: subStatus,
      resolvedSchoolId: resolvedSchoolId,
      userSuspended: false,
      sessionRevoked: false,
      revocationReason: null,
      anyCheckSucceeded: anyCheckSucceeded,
    );
  }

  bool _isStaleAuth(int epoch, String userId) =>
      epoch != _authEpoch || _supabase.auth.currentUser?.id != userId;

  Future<void> _performLoadUserData() async {
    final epoch = _authEpoch;
    final authUser = _supabase.auth.currentUser;
    final userId = authUser?.id;
    if (userId == null) return;
    if (!state.isSchoolSuspended) {
      state = state.copyWith(isLoading: true, errorMessage: null);
    }

    try {
      Map<String, dynamic>? resp;
      try {
        resp = await _supabase.from('users').select().eq('id', userId).maybeSingle();
      } catch (_) {
        if (_isStaleAuth(epoch, userId)) return;
        // Fallback via whitelisted RPCs when security_pre_request_guard blocks direct SELECT (PT401)
        try {
          final rpcUser = await _supabase.rpc('get_current_user_data');
          if (rpcUser is Map) {
            resp = Map<String, dynamic>.from(rpcUser);
          }
        } catch (_) {}
        if (_isStaleAuth(epoch, userId)) return;

        if (resp == null) {
          try {
            final status = await _supabase.rpc('check_user_access_status');
            if (_isStaleAuth(epoch, userId)) return;
            if (status is Map) {
              final reason = status['reason']?.toString();
              final rpcSchoolId = status['school_id']?.toString();
              if (reason == 'school_suspended') {
                if (rpcSchoolId != null && rpcSchoolId.isNotEmpty) {
                  _subscribeToSchoolChanges(rpcSchoolId, userId: userId);
                }
                await _persistAccessCache(
                  userId: userId,
                  schoolId: rpcSchoolId,
                  schoolSuspended: true,
                );
                if (_isStaleAuth(epoch, userId)) return;
                state = AdminAuthState(
                  isLoading: false,
                  isAuthenticated: true,
                  schoolIsActive: false,
                  schoolSubscriptionStatus: 'suspended',
                  accessVerified: true,
                );
                return;
              }
              if (reason == 'user_suspended') {
                await _signOutWithMessage(
                  'Ce compte administrateur est suspendu.',
                  accessDenied: true,
                );
                return;
              }
              if (reason == 'user_not_found') {
                await _signOutWithMessage(
                  'Profil introuvable dans public.users pour ${authUser?.email ?? userId}. Le compte existe dans Auth mais aucun profil public.users n’y est lié.',
                );
                return;
              }
            }
          } catch (_) {}
          rethrow;
        }
      }

      if (_isStaleAuth(epoch, userId)) return;

      if (resp == null) {
        await _signOutWithMessage(
          'Profil introuvable dans public.users pour ${authUser?.email ?? userId}.',
        );
        return;
      }

      final user = UserModel.fromJson(resp);
      if (!['admin', 'staff', 'owner', 'manager', 'super_admin'].contains(user.role)) {
        await _signOutWithMessage(
          'Access denied. This dashboard is for school administrators only (current role: ${user.role}).',
          accessDenied: true,
        );
        return;
      }

      if (!user.isActive) {
        await _signOutWithMessage(
          'Ce compte administrateur est suspendu.',
          accessDenied: true,
        );
        return;
      }

      final access = await _evaluateSchoolAccess(user.schoolId);
      if (_isStaleAuth(epoch, userId)) return;
      if (access.sessionRevoked) {
        await _signOutWithMessage(
          access.revocationReason ??
              'Votre session sur cet appareil a été déconnectée à distance par un administrateur.',
          accessDenied: true,
        );
        return;
      }
      if (access.userSuspended) {
        await _signOutWithMessage(
          'Ce compte administrateur est suspendu.',
          accessDenied: true,
        );
        return;
      }

      final resolvedSchoolId = access.resolvedSchoolId ?? user.schoolId;
      if (resolvedSchoolId != null && resolvedSchoolId.isNotEmpty) {
        _subscribeToSchoolChanges(resolvedSchoolId, userId: userId);
      }

      final bool schoolSuspended =
          !access.schoolIsActive ||
          access.subStatus == 'suspended' ||
          access.subStatus == 'cancelled';

      await _persistAccessCache(
        userId: userId,
        schoolId: resolvedSchoolId,
        role: user.role,
        schoolSuspended: schoolSuspended,
      );
      if (_isStaleAuth(epoch, userId)) return;

      state = state.copyWith(
        isLoading: false,
        isAuthenticated: true,
        isLoggingOut: false,
        user: user,
        errorMessage: null,
        accessDenied: false,
        schoolSubscriptionStatus: access.subStatus ?? 'active',
        schoolIsActive: !schoolSuspended,
        accessVerified: true,
        dataEpoch: _authEpoch,
      );

      if (!schoolSuspended) {
        final forceNew = _forceNewTrackedSession;
        _forceNewTrackedSession = false;
        unawaited(
          AdminSessionService.instance.ensureRegistered(
            client: _supabase,
            forceNewSession: forceNew,
            onRevoked: (reason) => unawaited(
              _signOutWithMessage(reason, accessDenied: true),
            ),
          ),
        );
        _maybeRunDueBackup(user.schoolId);
      }
    } catch (e) {
      if (_isStaleAuth(epoch, userId)) return;
      final access = await _evaluateSchoolAccess(
        state.user?.schoolId ?? _cachedSchoolId,
      );
      if (_isStaleAuth(epoch, userId)) return;
      if (access.sessionRevoked) {
        await _signOutWithMessage(
          access.revocationReason ??
              'Votre session sur cet appareil a été déconnectée à distance par un administrateur.',
          accessDenied: true,
        );
        return;
      }
      if (access.userSuspended) {
        await _signOutWithMessage(
          'Ce compte administrateur est suspendu.',
          accessDenied: true,
        );
        return;
      }
      final resolvedSchoolId = access.resolvedSchoolId ?? _cachedSchoolId;
      if (resolvedSchoolId != null && resolvedSchoolId.isNotEmpty) {
        _subscribeToSchoolChanges(resolvedSchoolId, userId: userId);
      }
      final bool schoolSuspended = !access.anyCheckSucceeded
          ? state.isSchoolSuspended
          : (!access.schoolIsActive ||
              access.subStatus == 'suspended' ||
              access.subStatus == 'cancelled');
      if (access.anyCheckSucceeded) {
        await _persistAccessCache(
          userId: userId,
          schoolId: resolvedSchoolId,
          role: state.user?.role,
          schoolSuspended: schoolSuspended,
        );
      }
      if (_isStaleAuth(epoch, userId)) return;
      if (schoolSuspended) {
        state = state.copyWith(
          isLoading: false,
          isAuthenticated: true,
          schoolIsActive: false,
          schoolSubscriptionStatus: access.subStatus ?? 'suspended',
          accessVerified: true,
        );
        return;
      }
      state = state.copyWith(
        isLoading: false,
        accessVerified: true,
        errorMessage: UserFriendlyError.format(
          e,
          fallback: 'Unable to load your account right now. Please try again.',
        ),
      );
    }
  }

  /// Called immediately when SecurityTraceHttpClient intercepts 401/403 or PT401 revocation.
  Future<void> handleServerRevocation(String reason) async {
    final epoch = _authEpoch;
    final session = _supabase.auth.currentSession;
    final userId = session?.user.id ?? _supabase.auth.currentUser?.id;
    if (userId == null || !state.isAuthenticated) return;

    final lower = reason.toLowerCase();
    if (lower.contains('session has been terminated')) {
      await _signOutWithMessage(
        'Votre session sur cet appareil a été déconnectée à distance par un administrateur.',
        accessDenied: true,
      );
      return;
    }

    final isExplicitKillSwitch =
        lower.contains('pt401') ||
        lower.contains('school subscription is inactive') ||
        lower.contains('session has been revoked');

    if (isExplicitKillSwitch && !state.isSchoolSuspended) {
      state = state.copyWith(
        isAuthenticated: true,
        isLoading: false,
        schoolIsActive: false,
        schoolSubscriptionStatus: 'suspended',
        accessVerified: true,
      );
      unawaited(_persistAccessCache(
        userId: userId,
        schoolId: state.user?.schoolId ?? _cachedSchoolId,
        role: state.user?.role,
        schoolSuspended: true,
      ));
    }

    final now = DateTime.now();
    if (_lastRevocationVerifyAt != null &&
        now.difference(_lastRevocationVerifyAt!) < const Duration(milliseconds: 1500)) {
      return;
    }
    _lastRevocationVerifyAt = now;
    if (_isStaleAuth(epoch, userId)) return;
    await checkSchoolStatus();
  }

  Future<bool> checkSchoolStatus() {
    final existing = _checkStatusFuture;
    if (existing != null) return existing;
    final future = _performCheckSchoolStatus().whenComplete(() {
      _checkStatusFuture = null;
    });
    _checkStatusFuture = future;
    return future;
  }

  Future<bool> _performCheckSchoolStatus() async {
    final epoch = _authEpoch;
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return false;

    final wasSuspended = state.isSchoolSuspended;
    final access = await _evaluateSchoolAccess(state.user?.schoolId ?? _subscribedSchoolId);
    if (_isStaleAuth(epoch, userId)) return false;

    if (access.sessionRevoked) {
      await _signOutWithMessage(
        access.revocationReason ??
            'Votre session sur cet appareil a été déconnectée à distance par un administrateur.',
        accessDenied: true,
      );
      return false;
    }

    if (access.userSuspended) {
      await _signOutWithMessage(
        'Ce compte administrateur est suspendu.',
        accessDenied: true,
      );
      return false;
    }

    if (!access.anyCheckSucceeded) {
      return !state.isSchoolSuspended;
    }

    final resolvedSchoolId = access.resolvedSchoolId ?? _subscribedSchoolId;
    if (resolvedSchoolId != null && resolvedSchoolId.isNotEmpty) {
      _subscribeToSchoolChanges(resolvedSchoolId, userId: userId);
    }

    final isSuspended =
        !access.schoolIsActive ||
        access.subStatus == 'suspended' ||
        access.subStatus == 'cancelled';

    await _persistAccessCache(
      userId: userId,
      schoolId: resolvedSchoolId,
      role: state.user?.role,
      schoolSuspended: isSuspended,
    );
    if (_isStaleAuth(epoch, userId)) return false;

    if (wasSuspended && !isSuspended && state.user == null) {
      await _performLoadUserData();
      if (_isStaleAuth(epoch, userId)) return false;
      return !state.isSchoolSuspended;
    }

    state = state.copyWith(
      isAuthenticated: true,
      schoolIsActive: !isSuspended,
      schoolSubscriptionStatus: access.subStatus ?? state.schoolSubscriptionStatus,
      accessVerified: true,
    );
    return !isSuspended;
  }

  Future<String?> completeForcedPasswordChange(String newPassword) async {
    final userId = state.user?.id ?? _supabase.auth.currentUser?.id;
    if (userId == null) return 'Session expirée';
    try {
      await _supabase.auth.updateUser(UserAttributes(password: newPassword));
      await _supabase.from('users').update({
        'force_password_change': false,
        'initial_password': newPassword,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', userId);
      if (state.user != null) {
        state = state.copyWith(
          user: state.user!.copyWith(
            forcePasswordChange: false,
            initialPassword: newPassword,
          ),
        );
      }
      return null;
    } catch (e) {
      return UserFriendlyError.format(e);
    }
  }

  Future<bool> signIn(String email, String password) async {
    _authEpoch++;
    _forceNewTrackedSession = true;
    state = state.copyWith(
      isLoading: true,
      errorMessage: null,
      accessDenied: false,
      accessVerified: false,
    );
    try {
      await _supabase.auth.signInWithPassword(
        email: email.trim().toLowerCase(),
        password: password.trim(),
      );
      await _loadUserData();
      return state.isAuthenticated;
    } on AuthException catch (e) {
      _forceNewTrackedSession = false;
      state = state.copyWith(
        isLoading: false,
        accessVerified: true,
        errorMessage: UserFriendlyError.format(
          e,
          fallback: 'Unable to sign in. Please check your credentials and try again.',
        ),
      );
      return false;
    } catch (e) {
      _forceNewTrackedSession = false;
      state = state.copyWith(
        isLoading: false,
        accessVerified: true,
        errorMessage: UserFriendlyError.format(
          e,
          fallback: 'Unable to sign in right now. Please try again.',
        ),
      );
      return false;
    }
  }

  void beginLoggingOut() {
    if (!state.isLoggingOut) {
      state = state.copyWith(isLoggingOut: true);
    }
  }

  Future<void> signOut({
    bool global = false,
    Future<void> Function()? onFlushPendingWork,
  }) async {
    beginLoggingOut();
    try {
      await onFlushPendingWork?.call().timeout(const Duration(seconds: 8));
    } catch (_) {}

    _authEpoch++;
    _forceNewTrackedSession = false;
    _loadUserDataFuture = null;
    _checkStatusFuture = null;
    _lastRevocationVerifyAt = null;
    _pendingAuthError = null;
    _pendingAccessDenied = false;
    _unsubscribeRealtime();
    try {
      await AdminSessionService.instance.endSession(_supabase);
    } catch (_) {}
    _cachedSchoolId = null;
    SchoolContext.clearCache();
    SchoolDataSeeder.clearCache();
    try {
      await _supabase.auth.signOut(
        scope: global ? SignOutScope.global : SignOutScope.local,
      );
    } catch (_) {}
    await _clearLocalAuthCaches();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    } catch (_) {}
    state = AdminAuthState(
      accessVerified: true,
      isLoggingOut: false,
      dataEpoch: _authEpoch,
    );
  }

  void clearError() { state = state.copyWith(errorMessage: null, accessDenied: false); }
}