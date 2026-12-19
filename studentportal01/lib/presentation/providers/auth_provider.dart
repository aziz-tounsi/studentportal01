import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/models/user_model.dart';
import '../../data/models/enrollment_model.dart';
import '../../data/models/school_model.dart';
import '../../core/services/connectivity_service.dart';
import '../../core/services/tenant_session_cleanup.dart';
import '../../data/services/offline_cache_service.dart';

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier();
});

/// Returns true if an exception represents a server-side session revocation or
/// suspension guard rejection (401/403 or PostgREST P0001 pre-request error).
bool isSessionRevocationError(Object error) {
  if (error is PostgrestException) {
    final code = (error.code ?? '').trim().toUpperCase();
    if (code == '401' || code == '403' || code == 'PT401' || code == 'PT403') {
      return true;
    }
  }
  final lower = error.toString().toLowerCase();
  return lower.contains('401: unauthorized') ||
      lower.contains('session has been revoked') ||
      lower.contains('session has been terminated') ||
      lower.contains('school subscription is inactive') ||
      lower.contains('code: pt401') ||
      lower.contains('status: 401');
}

class StudentLoginAccount {
  final String id;
  final String fullName;
  final String? niveauCode;
  final String? studentCode;

  const StudentLoginAccount({
    required this.id,
    required this.fullName,
    this.niveauCode,
    this.studentCode,
  });
}

class AuthState {
  final bool isLoading;
  final bool isAuthenticated;
  final UserModel? user;
  final SchoolModel? school;
  final EnrollmentModel? enrollment;
  final String? errorMessage;
  final bool accessDenied; // Non-student tried to login
  final bool schoolSuspended; // School SaaS subscription suspended
  final bool accessVerified; // True once startup access check confirmed unlocked or locked
  final int schoolConfigVersion; // Incremented on live school branding / contact / visibility updates

  AuthState({
    this.isLoading = false,
    this.isAuthenticated = false,
    this.user,
    this.school,
    this.enrollment,
    this.errorMessage,
    this.accessDenied = false,
    this.schoolSuspended = false,
    this.accessVerified = false,
    this.schoolConfigVersion = 0,
  });

  AuthState copyWith({
    bool? isLoading,
    bool? isAuthenticated,
    UserModel? user,
    SchoolModel? school,
    EnrollmentModel? enrollment,
    String? errorMessage,
    bool? accessDenied,
    bool? schoolSuspended,
    bool? accessVerified,
    int? schoolConfigVersion,
  }) {
    return AuthState(
      isLoading: isLoading ?? this.isLoading,
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      user: user ?? this.user,
      school: school ?? this.school,
      enrollment: enrollment ?? this.enrollment,
      errorMessage: errorMessage,
      accessDenied: accessDenied ?? this.accessDenied,
      schoolSuspended: schoolSuspended ?? this.schoolSuspended,
      accessVerified: accessVerified ?? this.accessVerified,
      schoolConfigVersion: schoolConfigVersion ?? this.schoolConfigVersion,
    );
  }

  bool get isAccessLocked =>
      schoolSuspended || (user != null && user!.isSuspended);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AuthState &&
        other.isLoading == isLoading &&
        other.isAuthenticated == isAuthenticated &&
        other.user == user &&
        other.school == school &&
        other.enrollment == enrollment &&
        other.errorMessage == errorMessage &&
        other.accessDenied == accessDenied &&
        other.schoolSuspended == schoolSuspended &&
        other.accessVerified == accessVerified &&
        other.schoolConfigVersion == schoolConfigVersion;
  }

  @override
  int get hashCode => Object.hash(
    isLoading,
    isAuthenticated,
    user,
    school,
    enrollment,
    errorMessage,
    accessDenied,
    schoolSuspended,
    accessVerified,
    schoolConfigVersion,
  );
}

class AuthNotifier extends StateNotifier<AuthState> {
  AuthNotifier()
      : _supabase = Supabase.instance.client,
        _enableRealtime = true,
        super(AuthState(isLoading: true)) {
    _init();
  }

  @visibleForTesting
  AuthNotifier.testing({SupabaseClient? supabaseClient})
      : _supabase = supabaseClient ?? Supabase.instance.client,
        _enableRealtime = false,
        super(AuthState(isLoading: false, accessVerified: true));

  final SupabaseClient _supabase;
  final bool _enableRealtime;
  RealtimeChannel? _userChannel;
  RealtimeChannel? _schoolChannel;
  RealtimeChannel? _schoolSubChannel;
  RealtimeChannel? _schoolSettingsChannel;
  RealtimeChannel? _schoolSettingsBroadcastChannel;
  RealtimeChannel? _pendingResetChannel;
  String? _subscribedPendingResetId;
  String? _subscribedUserId;
  String? _subscribedSchoolId;
  Future<void>? _activeLoadFuture;
  bool _queuedReload = false;
  DateTime? _lastRevocationVerifyAt;
  String? _initialLoadStartedUserId;

  void _init() {
    debugPrint('AuthNotifier: Initializing...');

    // Verify existing Supabase session UID BEFORE ever hydrating offline cache.
    // Never load another user's or another school's cached identity on startup.
    final initialSessionUid = _supabase.auth.currentSession?.user.id;
    OfflineCacheService.instance.enforceSessionOwnerSync(initialSessionUid);
    if (initialSessionUid == null) {
      TenantSessionCleanup.purgeSyncForMismatch();
    } else {
      _loadCachedUserImmediately(expectedUserId: initialSessionUid);
    }

    _supabase.auth.onAuthStateChange.listen(
      (data) {
        final event = data.event;
        final session = data.session;
        debugPrint('AuthNotifier: Auth event: $event, hasSession: ${session != null}');

        if (event == AuthChangeEvent.initialSession) {
          if (session != null) {
            OfflineCacheService.instance.enforceSessionOwnerSync(session.user.id);
            if (_initialLoadStartedUserId == session.user.id) {
              _initialLoadStartedUserId = null;
              return;
            }
            final sameUser = state.user?.id == session.user.id;
            _loadUserData(silent: sameUser && state.isAccessLocked).then((_) {
              _subscribeToUserChanges();
            });
          } else {
            _initialLoadStartedUserId = null;
            _unsubscribeFromUserChanges();
            TenantSessionCleanup.purgeSyncForMismatch();
            debugPrint('AuthNotifier: No session on initialSession');
            state = AuthState(isLoading: false, accessVerified: true);
          }
        } else if (event == AuthChangeEvent.signedIn) {
          if (session != null) {
            final switchedUser = state.user != null && state.user!.id != session.user.id;
            if (switchedUser) {
              _unsubscribeFromUserChanges();
              state = AuthState(isLoading: true, accessVerified: false);
            }
            OfflineCacheService.instance.enforceSessionOwnerSync(session.user.id);
            _loadUserData(silent: !switchedUser && state.isAccessLocked).then((_) {
              _subscribeToUserChanges();
            });
          }
        } else if (event == AuthChangeEvent.signedOut) {
          final prevUid = state.user?.id;
          _initialLoadStartedUserId = null;
          _unsubscribeFromUserChanges();
          state = AuthState(accessVerified: true);
          unawaited(
            TenantSessionCleanup.purgeAccountData(
              previousUserId: prevUid,
              revokePushToken: false,
            ),
          );
        } else if (event == AuthChangeEvent.tokenRefreshed) {
          if (session != null) {
            final switchedUser = state.user != null && state.user!.id != session.user.id;
            OfflineCacheService.instance.enforceSessionOwnerSync(session.user.id);
            _loadUserData(silent: !switchedUser).then((_) {
              _subscribeToUserChanges();
            });
          }
        }
      },
      onError: (error) {
        debugPrint('AuthNotifier: Auth stream error (network?): $error');
        if (!isSessionRevocationError(error)) {
          ConnectivityService.instance.reportNetworkError(error);
        }
      },
    );

    // Immediate startup check
    final session = _supabase.auth.currentSession;
    debugPrint('AuthNotifier: Initial session check: ${session != null}');
    if (session != null) {
      _initialLoadStartedUserId = session.user.id;
      _loadUserData(silent: state.isAccessLocked).then((_) {
        _subscribeToUserChanges();
      });
    } else {
      Future.delayed(const Duration(seconds: 2), () {
        if (!state.accessVerified && _supabase.auth.currentSession == null) {
          TenantSessionCleanup.purgeSyncForMismatch();
          debugPrint('AuthNotifier: Timeout waiting for session, marking as not authenticated');
          state = AuthState(isLoading: false, accessVerified: true);
        }
      });
    }
  }

  void _loadCachedUserImmediately({required String? expectedUserId}) {
    if (expectedUserId == null || expectedUserId.isEmpty) return;
    try {
      final cachedUserMap = OfflineCacheService.instance.getMap('cached_user');
      if (cachedUserMap == null) return;

      final user = UserModel.fromJson(cachedUserMap);
      if (user.id != expectedUserId) {
        debugPrint('AuthNotifier: Cached user ID mismatch (${user.id} != $expectedUserId) -> purging');
        TenantSessionCleanup.purgeSyncForMismatch();
        return;
      }

      final cachedEnrollmentMap = OfflineCacheService.instance.getMap('cached_enrollment');
      final cachedSchoolMap = OfflineCacheService.instance.getMap('cached_school');

      EnrollmentModel? enrollment;
      if (cachedEnrollmentMap != null) {
        final parsedEnr = EnrollmentModel.fromJson(cachedEnrollmentMap);
        if (parsedEnr.userId == expectedUserId) {
          enrollment = parsedEnr;
        }
      }

      SchoolModel? school;
      if (cachedSchoolMap != null) {
        final parsedSchool = SchoolModel.fromJson(cachedSchoolMap);
        if (user.schoolId == null ||
            user.schoolId!.isEmpty ||
            parsedSchool.id == user.schoolId) {
          school = parsedSchool;
        }
      }

      if (user.schoolId != null && user.schoolId!.isNotEmpty) {
        OfflineCacheService.instance.enforceSessionOwnerSync(
          expectedUserId,
          schoolId: user.schoolId,
        );
      }

      final cachedSchoolSuspended =
          OfflineCacheService.instance.getBool('cached_school_suspended') ??
          (school != null && (!school.isActive || school.isSuspended));
      final isCachedLocked = cachedSchoolSuspended || user.isSuspended;

      state = AuthState(
        isLoading: !isCachedLocked,
        isAuthenticated: true,
        user: user,
        enrollment: enrollment,
        school: school,
        schoolSuspended: cachedSchoolSuspended,
        accessVerified: isCachedLocked,
      );
      debugPrint('AuthNotifier: Loaded verified cached user on startup: ${user.fullName}, locked=$isCachedLocked');
    } catch (e) {
      debugPrint('AuthNotifier: Error reading initial cached user: $e');
    }
  }

  /// Subscribe to real-time changes for the current user and school
  void _subscribeToUserChanges() {
    try {
      final userId = _supabase.auth.currentUser?.id;
      if (userId == null) return;

      final schoolId = state.user?.schoolId ??
          OfflineCacheService.instance.getMap('cached_user')?['school_id']?.toString();

      if (_subscribedUserId == userId &&
          _userChannel != null &&
          (schoolId == null ||
              schoolId.isEmpty ||
              (_subscribedSchoolId == schoolId &&
                  _schoolChannel != null &&
                  _schoolSubChannel != null &&
                  _schoolSettingsChannel != null &&
                  _schoolSettingsBroadcastChannel != null))) {
        return;
      }

      _unsubscribeFromUserChanges();
      _subscribedUserId = userId;
      _subscribedSchoolId = schoolId;

      debugPrint('AuthNotifier: Subscribing to real-time updates for user $userId');

      _userChannel = _supabase
          .channel('user_changes_$userId')
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'users',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'id',
              value: userId,
            ),
            callback: (payload) {
              debugPrint('AuthNotifier: Real-time update received for user!');
              final newData = payload.newRecord;
              if (newData.isEmpty) {
                _loadUserData(silent: true);
                return;
              }

              if (state.user != null) {
                try {
                  final wasLocked = state.isAccessLocked;
                  final merged = {
                    ...state.user!.toJson(),
                    ...newData,
                  };
                  final updatedUser = UserModel.fromJson(merged);

                  // If suspended -> lock IMMEDIATELY on this frame.
                  // If previously locked and user now appears active -> verify full access (school/subscription) before unlocking!
                  if (updatedUser.isSuspended || !wasLocked) {
                    state = state.copyWith(
                      isAuthenticated: true,
                      isLoading: false,
                      user: updatedUser,
                      accessVerified: true,
                    );
                    OfflineCacheService.instance.setJson('cached_user', updatedUser.toJson());
                  } else {
                    _loadUserData(silent: true);
                  }
                } catch (e) {
                  debugPrint('AuthNotifier: Error parsing real-time update: $e');
                  _loadUserData(silent: true);
                }
              } else {
                _loadUserData(silent: true);
              }
            },
          )
          .subscribe();

      if (schoolId != null && schoolId.isNotEmpty) {
        _schoolChannel = _supabase
            .channel('school_changes_$schoolId')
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
                final bool isSuspended = !isActive || status == 'suspended' || status == 'inactive';
                debugPrint('AuthNotifier: Realtime school update: is_active=$isActive, status=$status');
                if (isSuspended) {
                  state = state.copyWith(schoolSuspended: true, accessVerified: true);
                  OfflineCacheService.instance.setBool('cached_school_suspended', true);
                } else {
                  _onSchoolConfigChanged(schoolId);
                }
              },
            )
            .subscribe();

        _schoolSubChannel = _supabase
            .channel('school_sub_changes_$schoolId')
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
                final status = newSub['status']?.toString();
                final bool isSuspended = status == 'suspended';
                debugPrint('AuthNotifier: Realtime school_subscription update: status=$status');
                if (isSuspended) {
                  state = state.copyWith(schoolSuspended: true, accessVerified: true);
                  OfflineCacheService.instance.setBool('cached_school_suspended', true);
                } else {
                  _loadUserData(silent: true);
                }
              },
            )
            .subscribe();

        _schoolSettingsChannel = _supabase
            .channel('app_settings_changes_$schoolId')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'app_settings',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'school_id',
                value: schoolId,
              ),
              callback: (_) => _onSchoolConfigChanged(schoolId),
            )
            .subscribe();

        _schoolSettingsBroadcastChannel = _supabase
            .channel('school_settings_$schoolId')
            .onBroadcast(
              event: 'school_config_updated',
              callback: (_) => _onSchoolConfigChanged(schoolId),
            )
            .subscribe();
      }
    } catch (e) {
      debugPrint('AuthNotifier: Error setting up realtime subscription: $e');
    }
  }

  void _onSchoolConfigChanged(String schoolId) {
    if (_disposed) return;
    debugPrint('AuthNotifier: Live school config update detected for $schoolId');
    unawaited(OfflineCacheService.instance.remove('school_$schoolId'));
    unawaited(OfflineCacheService.instance.remove('contact_info_$schoolId'));
    state = state.copyWith(
      schoolConfigVersion: state.schoolConfigVersion + 1,
    );
    unawaited(_loadUserData(silent: true));
  }

  /// Unsubscribe from real-time changes
  void _unsubscribeFromUserChanges() {
    _subscribedUserId = null;
    _subscribedSchoolId = null;
    if (_userChannel != null) {
      debugPrint('AuthNotifier: Unsubscribing from real-time user updates');
      _supabase.removeChannel(_userChannel!);
      _userChannel = null;
    }
    if (_schoolChannel != null) {
      debugPrint('AuthNotifier: Unsubscribing from real-time school updates');
      _supabase.removeChannel(_schoolChannel!);
      _schoolChannel = null;
    }
    if (_schoolSubChannel != null) {
      debugPrint('AuthNotifier: Unsubscribing from real-time school subscription updates');
      _supabase.removeChannel(_schoolSubChannel!);
      _schoolSubChannel = null;
    }
    if (_schoolSettingsChannel != null) {
      _supabase.removeChannel(_schoolSettingsChannel!);
      _schoolSettingsChannel = null;
    }
    if (_schoolSettingsBroadcastChannel != null) {
      _supabase.removeChannel(_schoolSettingsBroadcastChannel!);
      _schoolSettingsBroadcastChannel = null;
    }
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _unsubscribeFromUserChanges();
    stopPendingResetBroadcast();
    super.dispose();
  }

  Future<void> _loadUserData({bool silent = false}) async {
    if (_activeLoadFuture != null) {
      _queuedReload = true;
      await _activeLoadFuture;
      return;
    }

    do {
      _queuedReload = false;
      _activeLoadFuture = _performLoadUserData(silent: silent);
      try {
        await _activeLoadFuture!.timeout(const Duration(seconds: 25));
      } on TimeoutException {
        debugPrint('AuthProvider: user load timed out; releasing startup guard');
        if (!state.accessVerified && !_disposed) {
          final uid = _supabase.auth.currentUser?.id;
          final cachedMap = OfflineCacheService.instance.getMap('cached_user');
          if (uid != null && cachedMap != null && cachedMap['id']?.toString() == uid) {
            state = AuthState(
              isLoading: false,
              isAuthenticated: true,
              user: UserModel.fromJson(cachedMap),
              accessVerified: true,
              schoolSuspended: OfflineCacheService.instance
                      .getBool('cached_school_suspended') ??
                  false,
            );
          } else {
            state = AuthState(isLoading: false, accessVerified: true);
          }
        }
      } finally {
        _activeLoadFuture = null;
      }
    } while (_queuedReload && !_disposed);
  }

  UserModel? _buildBaseUserForLock(String userId) {
    if (state.user != null && state.user!.id == userId) return state.user;
    final cachedUserMap = OfflineCacheService.instance.getMap('cached_user');
    if (cachedUserMap != null && cachedUserMap['id']?.toString() == userId) {
      try {
        return UserModel.fromJson(cachedUserMap);
      } catch (_) {}
    }
    final authUser = _supabase.auth.currentUser;
    if (authUser == null || authUser.id != userId) return null;
    final meta = authUser.userMetadata ?? const <String, dynamic>{};
    return UserModel(
      id: userId,
      schoolId: meta['school_id']?.toString(),
      role: 'student',
      fullName: meta['full_name']?.toString() ?? 'Élève',
      email: authUser.email ?? '',
      isActive: false,
      accountStatus: 'paused_unpaid',
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
  }

  void _applyServerSuspensionLock({
    required String userId,
    bool schoolSuspended = false,
  }) {
    final baseUser = _buildBaseUserForLock(userId);
    final lockedUser = baseUser == null
        ? null
        : (schoolSuspended
            ? baseUser
            : baseUser.copyWith(isActive: false, accountStatus: 'paused_unpaid'));

    final cachedEnrollmentMap = OfflineCacheService.instance.getMap('cached_enrollment');
    EnrollmentModel? verifiedEnrollment =
        (state.enrollment != null && state.enrollment!.userId == userId)
            ? state.enrollment
            : null;
    if (verifiedEnrollment == null &&
        cachedEnrollmentMap != null &&
        cachedEnrollmentMap['user_id']?.toString() == userId) {
      verifiedEnrollment = EnrollmentModel.fromJson(cachedEnrollmentMap);
    }

    final cachedSchoolMap = OfflineCacheService.instance.getMap('cached_school');
    SchoolModel? verifiedSchool = (state.school != null &&
            (lockedUser?.schoolId == null ||
                state.school!.id == lockedUser!.schoolId))
        ? state.school
        : null;
    if (verifiedSchool == null && cachedSchoolMap != null) {
      final parsed = SchoolModel.fromJson(cachedSchoolMap);
      if (lockedUser?.schoolId == null ||
          lockedUser!.schoolId!.isEmpty ||
          parsed.id == lockedUser.schoolId) {
        verifiedSchool = parsed;
      }
    }

    state = AuthState(
      isLoading: false,
      isAuthenticated: true,
      user: lockedUser,
      enrollment: verifiedEnrollment,
      school: verifiedSchool,
      errorMessage: null,
      accessDenied: false,
      schoolSuspended: schoolSuspended,
      accessVerified: true,
    );

    if (lockedUser != null) {
      OfflineCacheService.instance.setJson('cached_user', lockedUser.toJson());
    }
    OfflineCacheService.instance.setBool('cached_school_suspended', schoolSuspended);
    debugPrint('AuthProvider: Applied server suspension lock (schoolSuspended=$schoolSuspended)');
  }

  Future<void> _performLoadUserData({bool silent = false}) async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      debugPrint('AuthProvider: No current user ID');
      state = AuthState(isLoading: false, accessVerified: true);
      return;
    }

    final switchingAccount = state.user != null && state.user!.id != userId;
    if (switchingAccount) {
      _unsubscribeFromUserChanges();
      state = AuthState(isLoading: true, accessVerified: false);
      await TenantSessionCleanup.purgeAccountData(
        previousUserId: state.user?.id,
        revokePushToken: false,
      );
    }

    await OfflineCacheService.instance.bindSessionScope(
      userId: userId,
      schoolId: switchingAccount ? null : state.user?.schoolId,
    );

    debugPrint('AuthProvider: Loading user data for $userId (silent=$silent)');
    if (!silent && !state.isAccessLocked && !switchingAccount) {
      state = state.copyWith(isLoading: true);
    }

    // Offline fast-path: if device is already confirmed offline and we have a verified
    // cached profile for this userId, restore immediately instead of waiting on RPC/REST timeouts.
    if (ConnectivityService.instance.isOffline && !switchingAccount) {
      final cachedUserMap = OfflineCacheService.instance.getMap('cached_user');
      if (cachedUserMap != null && cachedUserMap['id']?.toString() == userId) {
        final cachedEnrollmentMap = OfflineCacheService.instance.getMap('cached_enrollment');
        final cachedSchoolMap = OfflineCacheService.instance.getMap('cached_school');
        final cachedUser = UserModel.fromJson(cachedUserMap);

        SchoolModel? cachedSchool;
        if (cachedSchoolMap != null) {
          final parsedSchool = SchoolModel.fromJson(cachedSchoolMap);
          if (cachedUser.schoolId == null ||
              cachedUser.schoolId!.isEmpty ||
              parsedSchool.id == cachedUser.schoolId) {
            cachedSchool = parsedSchool;
          }
        }

        EnrollmentModel? cachedEnrollment;
        if (cachedEnrollmentMap != null) {
          final parsedEnr = EnrollmentModel.fromJson(cachedEnrollmentMap);
          if (parsedEnr.userId == userId) {
            cachedEnrollment = parsedEnr;
          }
        }

        final cachedSchoolSuspended =
            OfflineCacheService.instance.getBool('cached_school_suspended') ??
            (cachedSchool != null && (!cachedSchool.isActive || cachedSchool.isSuspended));
        final wasLocked = cachedUser.isSuspended || cachedSchoolSuspended;

        final effectiveUser = wasLocked && !cachedUser.isSuspended
            ? cachedUser.copyWith(accountStatus: 'paused_unpaid', isActive: false)
            : cachedUser;

        state = AuthState(
          isLoading: false,
          isAuthenticated: true,
          user: effectiveUser,
          enrollment: cachedEnrollment,
          school: cachedSchool,
          schoolSuspended: wasLocked ? cachedSchoolSuspended : false,
          accessVerified: true,
          schoolConfigVersion: state.schoolConfigVersion,
        );
        return;
      }
    }

    try {
      // 0. Fast authoritative access check FIRST (exempt from security_pre_request_guard).
      // Prevents suspended accounts from hitting blocked REST tables or lagging/flashing HomeScreen.
      bool rpcAccessConfirmedOpen = false;
      try {
        final accessCheck = await _supabase
            .rpc('check_user_access_status')
            .timeout(const Duration(seconds: 6));
        if (accessCheck != null && accessCheck is Map) {
          final isLocked = accessCheck['is_locked'] == true;
          final reason = accessCheck['reason']?.toString();
          if (isLocked && reason != 'user_not_found') {
            final isSchoolSusp = reason == 'school_suspended';
            if (state.user == null) {
              try {
                final rpcUser = await _supabase
                    .rpc('get_current_user_data')
                    .timeout(const Duration(seconds: 5));
                if (rpcUser != null && rpcUser is Map) {
                  final u = UserModel.fromJson(Map<String, dynamic>.from(rpcUser));
                  OfflineCacheService.instance.setJson('cached_user', u.toJson());
                }
              } catch (_) {}
            }
            _applyServerSuspensionLock(
              userId: userId,
              schoolSuspended: isSchoolSusp,
            );
            ConnectivityService.instance.reportNetworkSuccess();
            return;
          }
          if (accessCheck['is_locked'] == false) {
            rpcAccessConfirmedOpen = true;
          }
        }
      } catch (e) {
        if (isSessionRevocationError(e)) {
          _applyServerSuspensionLock(userId: userId, schoolSuspended: false);
          return;
        }
        debugPrint('AuthProvider: Pre-check check_user_access_status failed: $e');
      }

      // Load user profile - use explicit column selection to avoid 406 errors
      Map<String, dynamic>? userResponse;
      bool serverRevoked = false;

      try {
        userResponse = await _supabase
            .from('users')
            .select('id, school_id, role, full_name, email, phone, photo_url, student_code, date_of_birth, address, created_at, updated_at, niveau, niveau_code, section_code, niveau_id, section_id, initial_password, account_status, is_active')
            .eq('id', userId)
            .maybeSingle()
            .timeout(const Duration(seconds: 5));
      } catch (e) {
        debugPrint('AuthProvider: Error fetching user (RLS/pre-request?): $e');
        if (isSessionRevocationError(e)) {
          serverRevoked = true;
        }
        // Try using RPC function that bypasses RLS
        try {
          final rpcResult = await _supabase
              .rpc('get_current_user_data')
              .timeout(const Duration(seconds: 5));
          if (rpcResult != null) {
            userResponse = Map<String, dynamic>.from(rpcResult as Map);
          }
        } catch (rpcError) {
          debugPrint('AuthProvider: RPC fallback also failed: $rpcError');
          if (isSessionRevocationError(rpcError)) {
            serverRevoked = true;
          }
        }
      }

      if (userResponse == null) {
        // Query authoritative access-status RPC if pre-check didn't run cleanly
        bool rpcSaysLocked = false;
        bool rpcSaysSchoolSuspended = false;
        if (!rpcAccessConfirmedOpen) {
          try {
            final accessCheck = await _supabase.rpc('check_user_access_status');
            if (accessCheck != null && accessCheck is Map) {
              rpcSaysLocked = accessCheck['is_locked'] == true;
              final reason = accessCheck['reason']?.toString();
              if (rpcSaysLocked && reason == 'school_suspended') {
                rpcSaysSchoolSuspended = true;
              }
            }
          } catch (accessErr) {
            if (isSessionRevocationError(accessErr)) {
              serverRevoked = true;
            }
          }
        }

        if (serverRevoked || rpcSaysLocked) {
          debugPrint('AuthProvider: Access locked by server ($userId), serverRevoked=$serverRevoked, schoolSuspended=$rpcSaysSchoolSuspended');
          _applyServerSuspensionLock(
            userId: userId,
            schoolSuspended: rpcSaysSchoolSuspended,
          );
          return;
        }

        debugPrint('AuthProvider: No user profile found for ID $userId (offline or RLS)');
        final cachedUserMap = OfflineCacheService.instance.getMap('cached_user');
        if (cachedUserMap != null && cachedUserMap['id']?.toString() == userId) {
          final cachedEnrollmentMap = OfflineCacheService.instance.getMap('cached_enrollment');
          final cachedSchoolMap = OfflineCacheService.instance.getMap('cached_school');
          final cachedUser = UserModel.fromJson(cachedUserMap);

          SchoolModel? cachedSchool;
          if (cachedSchoolMap != null) {
            final parsedSchool = SchoolModel.fromJson(cachedSchoolMap);
            if (cachedUser.schoolId == null ||
                cachedUser.schoolId!.isEmpty ||
                parsedSchool.id == cachedUser.schoolId) {
              cachedSchool = parsedSchool;
            }
          }

          EnrollmentModel? cachedEnrollment;
          if (cachedEnrollmentMap != null) {
            final parsedEnr = EnrollmentModel.fromJson(cachedEnrollmentMap);
            if (parsedEnr.userId == userId) {
              cachedEnrollment = parsedEnr;
            }
          }

          final cachedSchoolSuspended =
              OfflineCacheService.instance.getBool('cached_school_suspended') ??
              (cachedSchool != null && (!cachedSchool.isActive || cachedSchool.isSuspended));

          // CRITICAL SECURITY GUARD:
          // If the student or school was already suspended, NEVER allow an offline fallback
          // to reactivate them into the app!
          final wasLocked = cachedUser.isSuspended || cachedSchoolSuspended;

          final effectiveUser = wasLocked && !cachedUser.isSuspended
              ? cachedUser.copyWith(accountStatus: 'paused_unpaid', isActive: false)
              : cachedUser;

          state = AuthState(
            isLoading: false,
            isAuthenticated: true,
            user: effectiveUser,
            enrollment: cachedEnrollment,
            school: cachedSchool,
            errorMessage: null,
            accessDenied: false,
            schoolSuspended: wasLocked ? cachedSchoolSuspended : false,
            accessVerified: true,
            schoolConfigVersion: state.schoolConfigVersion,
          );
          ConnectivityService.instance.reportNetworkError('Server unreachable / offline');
          debugPrint('AuthProvider: Used offline cache for user profile (wasLocked=$wasLocked)');
          return;
        }

        state = AuthState(
          isLoading: false,
          accessVerified: true,
          errorMessage: 'Profil utilisateur non trouvé. Veuillez contacter l\'administration.',
        );
        return;
      }

      if (serverRevoked) {
        _applyServerSuspensionLock(userId: userId, schoolSuspended: false);
        return;
      }

      debugPrint('AuthProvider: User loaded: ${userResponse['email']}, school_id: ${userResponse['school_id']}');
      final user = UserModel.fromJson(userResponse);

      // ============================================
      // STUDENT APP: ROLE CHECK - STUDENTS ONLY
      // ============================================
      if (user.role != 'student') {
        // Non-student trying to access student app
        debugPrint('AuthProvider: User is not a student, role=${user.role}');
        _unsubscribeFromUserChanges();
        try {
          await _supabase.auth.signOut(scope: SignOutScope.local);
        } catch (_) {}
        await TenantSessionCleanup.purgeAccountData(
          previousUserId: userId,
          revokePushToken: false,
        );
        state = AuthState(
          accessDenied: true,
          accessVerified: true,
          errorMessage: 'Access denied. This app is for students only. Please use the admin dashboard.',
        );
        return;
      }

      // Load enrollment - try RPC first (bypasses RLS), then fallback to direct query
      debugPrint('AuthProvider: Loading enrollment...');
      Map<String, dynamic>? enrollmentData;

      // Try RPC function first (most reliable, bypasses RLS)
      try {
        final rpcResult = await _supabase.rpc('get_my_enrollment_data');
        if (rpcResult != null) {
          enrollmentData = Map<String, dynamic>.from(rpcResult as Map);
          debugPrint('AuthProvider: Got enrollment from RPC: classId=${enrollmentData['class_id']}');
        }
      } catch (e) {
        debugPrint('AuthProvider: RPC get_my_enrollment_data failed: $e');
      }

      // Fallback to direct query if RPC failed
      if (enrollmentData == null) {
        try {
          final enrollmentResponse = await _supabase
              .from('enrollments')
              .select('id, user_id, class_id, group_id, academic_year_id, created_at')
              .eq('user_id', userId)
              .maybeSingle();

          if (enrollmentResponse != null) {
            // Fetch related data separately
            final classId = enrollmentResponse['class_id'] as String?;
            final groupId = enrollmentResponse['group_id'] as String?;
            final academicYearId = enrollmentResponse['academic_year_id'] as String?;

            Map<String, dynamic>? classData;
            Map<String, dynamic>? groupData;
            Map<String, dynamic>? academicYearData;

            // Fetch class info
            if (classId != null) {
              try {
                classData = await _supabase
                    .from('classes')
                    .select('id, school_id, name, room, capacity, is_active, created_at, niveau_id, section_id')
                    .eq('id', classId)
                    .maybeSingle();

                if (classData != null) {
                  // Resolve niveau if present
                  final classNiveauId = classData['niveau_id'] as String? ?? userResponse['niveau_id'] as String?;
                  if (classNiveauId != null) {
                    try {
                      final niveauResp = await _supabase
                          .from('niveaux')
                          .select('id, code, name, name_ar, cycle, has_sections')
                          .eq('id', classNiveauId)
                          .maybeSingle();
                      if (niveauResp != null) {
                        classData['niveaux'] = niveauResp;
                      }
                    } catch (_) {}
                  }

                  // Resolve section if present
                  final classSectionId = classData['section_id'] as String? ?? userResponse['section_id'] as String?;
                  if (classSectionId != null) {
                    try {
                      final sectionResp = await _supabase
                          .from('sections')
                          .select('id, code, name, name_ar')
                          .eq('id', classSectionId)
                          .maybeSingle();
                      if (sectionResp != null) {
                        classData['sections'] = sectionResp;
                      }
                    } catch (_) {}
                  }
                }
              } catch (e) {
                debugPrint('AuthProvider: Error fetching class: $e');
              }
            }

            // Fetch group info
            if (groupId != null) {
              try {
                groupData = await _supabase
                    .from('groups')
                    .select('id, name, class_id, created_at')
                    .eq('id', groupId)
                    .maybeSingle();
              } catch (e) {
                debugPrint('AuthProvider: Error fetching group: $e');
              }
            }

            // Fetch academic year info
            if (academicYearId != null) {
              try {
                academicYearData = await _supabase
                    .from('academic_years')
                    .select('id, school_id, name, start_date, end_date, is_current, created_at')
                    .eq('id', academicYearId)
                    .maybeSingle();
              } catch (e) {
                debugPrint('AuthProvider: Error fetching academic year: $e');
              }
            }

            // Build enrollment with nested data
            enrollmentData = {
              ...enrollmentResponse,
              'classes': classData,
              'groups': groupData,
              'academic_years': academicYearData,
            };
          }
        } catch (e) {
          debugPrint('AuthProvider: Error fetching enrollment directly: $e');
        }
      }

      EnrollmentModel? enrollment;
      if (enrollmentData != null && enrollmentData['class_id'] != null) {
        enrollment = EnrollmentModel.fromJson(enrollmentData);
        debugPrint('AuthProvider: Enrollment loaded, classId=${enrollment.classId}, schoolId=${enrollmentData['classes']?['school_id']}');
      } else {
        debugPrint('AuthProvider: No enrollment found for user');
      }

      SchoolModel? school;
      bool schoolSuspended = false;
      bool userSuspendedByRpc = false;
      if (user.schoolId != null) {
        // Tier 1: Check authoritative check_user_access_status RPC
        try {
          final accessCheck = await _supabase.rpc('check_user_access_status');
          if (accessCheck != null && accessCheck is Map) {
            final isLocked = accessCheck['is_locked'] == true;
            final reason = accessCheck['reason']?.toString();
            if (isLocked) {
              if (reason == 'school_suspended') {
                schoolSuspended = true;
              } else if (reason == 'user_suspended') {
                userSuspendedByRpc = true;
              }
            }
          }
        } catch (e) {
          if (isSessionRevocationError(e) && !user.isSuspended) {
            userSuspendedByRpc = true;
          }
        }

        // Tier 2: Check authoritative check_school_active_status RPC
        try {
          final schoolCheck = await _supabase.rpc(
            'check_school_active_status',
            params: {'p_school_id': user.schoolId},
          );
          if (schoolCheck != null && schoolCheck is Map) {
            if (schoolCheck['is_suspended'] == true) {
              schoolSuspended = true;
            }
          }
        } catch (_) {}

        // Tier 3: Direct schools table query (isolated from join errors)
        try {
          final schoolResp = await _supabase
              .from('schools')
              .select('id, name, logo_url, address, phone, email, code, primary_color, secondary_color, is_active, created_at')
              .eq('id', user.schoolId!)
              .maybeSingle();
          if (schoolResp != null) {
            final isActiveSchool = schoolResp['is_active'] as bool? ?? true;
            if (!isActiveSchool) {
              schoolSuspended = true;
            }
            school = SchoolModel.fromJson({
              ...schoolResp,
              'is_active': isActiveSchool,
              'is_suspended': schoolSuspended,
            });
            debugPrint('AuthProvider: School loaded: ${school.name}, code=${school.code}, suspended=$schoolSuspended');
          } else {
            schoolSuspended = true;
          }
        } catch (e) {
          debugPrint('AuthProvider: Error loading school branding: $e');
        }

        // Tier 4: Direct subscription check
        try {
          final subResp = await _supabase
              .from('school_subscriptions')
              .select('status')
              .eq('school_id', user.schoolId!)
              .order('created_at', ascending: false)
              .limit(1)
              .maybeSingle();
          if (subResp != null && subResp['status'] == 'suspended') {
            schoolSuspended = true;
          }
        } catch (_) {}
      }

      final effectiveUser = (userSuspendedByRpc && !user.isSuspended)
          ? user.copyWith(accountStatus: 'paused_unpaid', isActive: false)
          : user;

      // Preserve cached school branding ONLY if it belongs to effectiveUser.schoolId
      if (school == null && effectiveUser.schoolId != null && effectiveUser.schoolId!.isNotEmpty) {
        final cachedSchoolMap = OfflineCacheService.instance.getMap('cached_school');
        if (cachedSchoolMap != null) {
          final parsed = SchoolModel.fromJson(cachedSchoolMap);
          if (parsed.id == effectiveUser.schoolId) {
            school = parsed;
          }
        }
        if (school == null &&
            state.school != null &&
            state.school!.id == effectiveUser.schoolId) {
          school = state.school;
        }
      }
      if (enrollment == null &&
          state.enrollment != null &&
          state.enrollment!.userId == effectiveUser.id) {
        enrollment = state.enrollment;
      }

      await OfflineCacheService.instance.bindSessionScope(
        userId: effectiveUser.id,
        schoolId: effectiveUser.schoolId,
      );

      state = AuthState(
        isLoading: false,
        isAuthenticated: true,
        user: effectiveUser,
        school: school,
        enrollment: enrollment,
        errorMessage: null,
        accessDenied: false,
        schoolSuspended: schoolSuspended,
        accessVerified: true,
        schoolConfigVersion: state.schoolConfigVersion,
      );

      // Save to identity-bound persistent offline cache
      OfflineCacheService.instance.setJson(
        'cached_user',
        effectiveUser.toJson(),
        userId: effectiveUser.id,
        schoolId: effectiveUser.schoolId,
      );
      OfflineCacheService.instance.setBool(
        'cached_school_suspended',
        schoolSuspended,
        userId: effectiveUser.id,
        schoolId: effectiveUser.schoolId,
      );
      if (enrollment != null) {
        OfflineCacheService.instance.setJson(
          'cached_enrollment',
          enrollment.toJson(),
          userId: effectiveUser.id,
          schoolId: effectiveUser.schoolId,
        );
      } else {
        OfflineCacheService.instance.remove('cached_enrollment');
      }
      if (school != null) {
        OfflineCacheService.instance.setJson(
          'cached_school',
          school.toJson(),
          userId: effectiveUser.id,
          schoolId: effectiveUser.schoolId,
        );
      }
      ConnectivityService.instance.reportNetworkSuccess();

      debugPrint('AuthProvider: Authentication complete, isAuthenticated=true, isAccessLocked=${state.isAccessLocked}, schoolSuspended=$schoolSuspended');
    } catch (e, stack) {
      debugPrint('AuthProvider: Error loading user data: $e');
      debugPrint('AuthProvider: Stack: $stack');

      if (isSessionRevocationError(e)) {
        _applyServerSuspensionLock(userId: userId, schoolSuspended: false);
        return;
      }

      ConnectivityService.instance.reportNetworkError(e);

      // Offline / Server down fallback ONLY for matching authenticated userId
      final cachedUserMap = OfflineCacheService.instance.getMap('cached_user');
      if (cachedUserMap != null && cachedUserMap['id']?.toString() == userId) {
        final cachedEnrollmentMap = OfflineCacheService.instance.getMap('cached_enrollment');
        final cachedSchoolMap = OfflineCacheService.instance.getMap('cached_school');
        final cachedUser = UserModel.fromJson(cachedUserMap);

        SchoolModel? cachedSchool;
        if (cachedSchoolMap != null) {
          final parsed = SchoolModel.fromJson(cachedSchoolMap);
          if (cachedUser.schoolId == null ||
              cachedUser.schoolId!.isEmpty ||
              parsed.id == cachedUser.schoolId) {
            cachedSchool = parsed;
          }
        }
        if (cachedSchool == null &&
            state.school != null &&
            cachedUser.schoolId != null &&
            state.school!.id == cachedUser.schoolId) {
          cachedSchool = state.school;
        }

        EnrollmentModel? cachedEnrollment;
        if (cachedEnrollmentMap != null) {
          final parsedEnr = EnrollmentModel.fromJson(cachedEnrollmentMap);
          if (parsedEnr.userId == userId) {
            cachedEnrollment = parsedEnr;
          }
        }
        if (cachedEnrollment == null &&
            state.enrollment != null &&
            state.enrollment!.userId == userId) {
          cachedEnrollment = state.enrollment;
        }

        final cachedSchoolSuspended =
            OfflineCacheService.instance.getBool('cached_school_suspended') ??
            (cachedSchool != null && (!cachedSchool.isActive || cachedSchool.isSuspended));

        final wasLocked = cachedUser.isSuspended || cachedSchoolSuspended;

        final effectiveUser = wasLocked && !cachedUser.isSuspended
            ? cachedUser.copyWith(accountStatus: 'paused_unpaid', isActive: false)
            : cachedUser;

        state = AuthState(
          isLoading: false,
          isAuthenticated: true,
          user: effectiveUser,
          enrollment: cachedEnrollment,
          school: cachedSchool,
          errorMessage: null,
          accessDenied: false,
          schoolSuspended: wasLocked ? cachedSchoolSuspended : false,
          accessVerified: true,
          schoolConfigVersion: state.schoolConfigVersion,
        );
        debugPrint('AuthProvider: Preserved verified session from offline cache after error (wasLocked=$wasLocked)');
        return;
      }

      state = AuthState(
        isLoading: false,
        isAuthenticated: false,
        accessVerified: true,
      );
    }
  }

  /// Called immediately when SecurityTraceHttpClient intercepts 401/403 or a
  /// PostgREST revocation guard error from any screen request.
  Future<void> handleServerRevocation(String reason) async {
    final session = _supabase.auth.currentSession;
    final userId = session?.user.id ?? _supabase.auth.currentUser?.id;
    if (userId == null) return;

    if (!state.isAccessLocked) {
      _applyServerSuspensionLock(userId: userId, schoolSuspended: false);
    }

    if (_activeLoadFuture != null) {
      await _activeLoadFuture;
      return;
    }

    final now = DateTime.now();
    if (_lastRevocationVerifyAt != null &&
        now.difference(_lastRevocationVerifyAt!) < const Duration(seconds: 2)) {
      return;
    }
    _lastRevocationVerifyAt = now;
    await _loadUserData(silent: true);
  }

  Future<bool> signIn(String identifier, String password) async {
    final accounts = await signInWithIdentifier(identifier, password);
    if (accounts != null && accounts.isNotEmpty) {
      return false;
    }
    return !state.accessDenied && state.isAuthenticated;
  }

  /// Signs in with email, phone number, or student code.
  /// Returns a list of candidate sibling profiles if multiple students share the same
  /// phone and password; returns null on direct success or failure.
  Future<List<StudentLoginAccount>?> signInWithIdentifier(
    String identifier,
    String password, {
    String? selectedUserId,
  }) async {
    final cleaned = identifier.trim();
    final previousUid = state.user?.id ?? _supabase.auth.currentUser?.id;
    _unsubscribeFromUserChanges();
    state = AuthState(
      isLoading: true,
      isAuthenticated: false,
      errorMessage: null,
      accessDenied: false,
      accessVerified: false,
    );
    await TenantSessionCleanup.purgeAccountData(
      previousUserId: previousUid,
      revokePushToken: previousUid != null,
      preserveDevicePreferences: true,
    );

    try {
      String loginEmail = cleaned;
      if (!cleaned.contains('@') || selectedUserId != null) {
        final response = await _supabase.functions.invoke(
          'student-login',
          body: {
            'identifier': cleaned,
            'password': password,
            'selected_user_id': ?selectedUserId,
          },
        );

        dynamic raw = response.data;
        if (raw is String) {
          try {
            raw = jsonDecode(raw);
          } catch (_) {}
        }

        if (response.status != 200 || raw is! Map) {
          final err = (raw is Map ? raw['error']?.toString() : null) ??
              'Invalid login credentials';
          state = state.copyWith(
            isLoading: false,
            errorMessage: err,
            accessVerified: true,
          );
          return null;
        }

        if (raw['multiple_accounts'] == true) {
          final rawAccounts = raw['accounts'] as List? ?? [];
          final accounts = rawAccounts
              .whereType<Map>()
              .map(
                (a) => StudentLoginAccount(
                  id: a['id']?.toString() ?? '',
                  fullName: a['full_name']?.toString() ?? '',
                  niveauCode: a['niveau_code']?.toString(),
                  studentCode: a['student_code']?.toString(),
                ),
              )
              .where((a) => a.id.isNotEmpty)
              .toList();
          state = state.copyWith(
            isLoading: false,
            accessVerified: true,
          );
          return accounts;
        }

        final resolvedEmail = raw['email']?.toString().trim() ?? '';
        if (resolvedEmail.isEmpty) {
          state = state.copyWith(
            isLoading: false,
            errorMessage: 'Invalid login credentials',
            accessVerified: true,
          );
          return null;
        }
        loginEmail = resolvedEmail;
      }

      await _supabase.auth.signInWithPassword(
        email: loginEmail,
        password: password,
      );
      if (_activeLoadFuture != null) {
        await _activeLoadFuture;
      } else {
        await _loadUserData();
      }
      _subscribeToUserChanges();
      return null;
    } on FunctionException catch (e) {
      dynamic details = e.details;
      String msg = 'Invalid login credentials';
      if (details is Map && details['error'] != null) {
        msg = details['error'].toString();
      } else if (details is String && details.isNotEmpty) {
        try {
          final decoded = jsonDecode(details);
          if (decoded is Map && decoded['error'] != null) {
            msg = decoded['error'].toString();
          }
        } catch (_) {}
      }
      state = state.copyWith(
        isLoading: false,
        errorMessage: msg,
        accessVerified: true,
      );
      return null;
    } on AuthException catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.message,
        accessVerified: true,
      );
      return null;
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.toString(),
        accessVerified: true,
      );
      return null;
    }
  }

  Future<void> signOut({bool global = false}) async {
    final prevUid = state.user?.id ?? _supabase.auth.currentUser?.id;
    _initialLoadStartedUserId = null;
    _unsubscribeFromUserChanges();
    await TenantSessionCleanup.purgeAccountData(
      previousUserId: prevUid,
      revokePushToken: prevUid != null,
      preserveDevicePreferences: true,
    );
    try {
      await _supabase.auth.signOut(
        scope: global ? SignOutScope.global : SignOutScope.local,
      );
    } catch (_) {}
    state = AuthState(accessVerified: true);
  }

  void clearError() {
    state = state.copyWith(errorMessage: null, accessDenied: false);
  }

  Future<bool> refreshUserData() async {
    debugPrint('AuthProvider: Refreshing user data...');
    final keepVisibleUi = state.isAuthenticated || state.isAccessLocked;
    if (!keepVisibleUi) {
      state = state.copyWith(isLoading: true);
    }
    await _loadUserData(silent: keepVisibleUi);
    final isLocked = state.isAccessLocked;
    debugPrint('AuthProvider: Refresh complete. isAccessLocked=$isLocked');
    return !isLocked;
  }

  Future<bool> checkAccessStatusSilently() async {
    if (_supabase.auth.currentUser == null) return false;
    await _loadUserData(silent: true);
    return !state.isAccessLocked;
  }

  Future<bool> updateProfilePhoto(String photoUrl) async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return false;

    try {
      await _supabase
          .from('users')
          .update({'photo_url': photoUrl})
          .eq('id', userId);

      state = state.copyWith(
        user: state.user?.copyWith(photoUrl: photoUrl),
      );
      return true;
    } catch (e) {
      return false;
    }
  }

  /// Request password reset - sends request to admin
  /// Works for any email - admin will verify
  static const _pendingResetIdKey = 'pending_password_reset_id';
  static const _pendingResetTokenKey = 'pending_password_reset_token';
  static const _pendingResetEmailKey = 'pending_password_reset_email';

  Future<void> _savePendingResetMetadata(dynamic rpcResult, String fallbackIdentifier) async {
    if (rpcResult is! Map) return;
    final reqId = rpcResult['request_id']?.toString();
    final token = rpcResult['reset_token']?.toString();
    final resolvedEmail = rpcResult['email']?.toString() ?? fallbackIdentifier.trim().toLowerCase();
    if (reqId == null || reqId.isEmpty || token == null || token.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pendingResetIdKey, reqId);
    await prefs.setString(_pendingResetTokenKey, token);
    await prefs.setString(_pendingResetEmailKey, resolvedEmail);
  }

  Future<bool> hasPendingPasswordReset() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(_pendingResetIdKey);
    final token = prefs.getString(_pendingResetTokenKey);
    return id != null && id.isNotEmpty && token != null && token.isNotEmpty;
  }

  Future<void> clearPendingPasswordReset({bool acknowledgeServer = false}) async {
    stopPendingResetBroadcast();
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(_pendingResetIdKey);
    final token = prefs.getString(_pendingResetTokenKey);
    if (acknowledgeServer && id != null && id.isNotEmpty && token != null && token.isNotEmpty) {
      try {
        await _supabase.rpc('acknowledge_password_reset_notification', params: {
          'p_request_id': id,
          'p_reset_token': token,
        });
      } catch (_) {}
    }
    await prefs.remove(_pendingResetIdKey);
    await prefs.remove(_pendingResetTokenKey);
    await prefs.remove(_pendingResetEmailKey);
  }

  Future<Map<String, dynamic>?> checkPendingPasswordResetStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final reqId = prefs.getString(_pendingResetIdKey);
    final token = prefs.getString(_pendingResetTokenKey);
    final email = prefs.getString(_pendingResetEmailKey);
    if (reqId == null || reqId.isEmpty || token == null || token.isEmpty) {
      return null;
    }

    try {
      final res = await _supabase.rpc('check_password_reset_status', params: {
        'p_request_id': reqId,
        'p_reset_token': token,
        if (email != null && email.isNotEmpty) 'p_email': email,
      });
      if (res is! Map) return null;
      final map = Map<String, dynamic>.from(res);
      if (map['found'] != true) {
        await clearPendingPasswordReset();
        return null;
      }
      final status = (map['status']?.toString() ?? '').toLowerCase();
      if (status == 'completed') {
        await clearPendingPasswordReset();
        return null;
      }
      if (status == 'rejected' && map['student_notified'] == true) {
        await clearPendingPasswordReset();
        return null;
      }
      map['reset_token'] = token;
      return map;
    } catch (e) {
      debugPrint('checkPendingPasswordResetStatus error: $e');
      return null;
    }
  }

  Future<String?> completeApprovedPasswordReset({
    required String requestId,
    required String resetToken,
    required String newPassword,
  }) async {
    final response = await _supabase.functions.invoke(
      'student-password-reset',
      body: {
        'action': 'complete_reset',
        'request_id': requestId,
        'reset_token': resetToken,
        'new_password': newPassword,
      },
    );

    dynamic raw = response.data;
    if (raw is String) {
      try {
        raw = jsonDecode(raw);
      } catch (_) {}
    }

    if (response.status != 200 || raw is! Map || raw['success'] != true) {
      final err = (raw is Map ? raw['error']?.toString() : null) ??
          'Impossible de mettre à jour le mot de passe.';
      throw Exception(err);
    }

    await clearPendingPasswordReset();
    return raw['email']?.toString();
  }

  Future<void> requestPasswordReset(String email) async {
    final trimmed = email.trim();
    if (trimmed.isEmpty) {
      throw Exception('invalid_format');
    }

    dynamic rpcResult;
    try {
      final response = await _supabase.functions.invoke(
        'student-password-reset',
        body: {
          'action': 'create_request',
          'identifier': trimmed,
        },
      );
      if (response.status >= 200 && response.status < 300) {
        final rawData = response.data;
        if (rawData is String && rawData.isNotEmpty) {
          rpcResult = jsonDecode(rawData);
        } else {
          rpcResult = rawData;
        }
      }
    } on FunctionException catch (e) {
      final rawDetails = e.details;
      if (rawDetails is Map && rawDetails['error_code'] != null) {
        rpcResult = rawDetails;
      } else if (e.status >= 400 && e.status < 500 && e.status != 404) {
        if (rawDetails is String && rawDetails.isNotEmpty) {
          try {
            rpcResult = jsonDecode(rawDetails);
          } catch (_) {}
        }
      }
    } catch (_) {
      // Fallback cleanly to direct RPC on network/transport or test mock issues.
    }

    rpcResult ??= await _supabase.rpc(
      'create_password_reset_request',
      params: {'p_email': trimmed},
    );

    if (rpcResult is Map) {
      if (rpcResult['success'] != true) {
        final errorCode = rpcResult['error_code']?.toString().trim() ?? '';
        final message = rpcResult['message']?.toString().trim() ?? '';
        if (errorCode.isNotEmpty) {
          throw Exception(errorCode);
        }
        throw Exception(
          message.isNotEmpty ? message : 'invalid_format',
        );
      }

      final reqId = rpcResult['request_id']?.toString();
      final token = rpcResult['reset_token']?.toString();
      if (reqId != null && reqId.isNotEmpty && token != null && token.isNotEmpty) {
        await _savePendingResetMetadata(rpcResult, trimmed);
      } else {
        // Formal email/phone did not match any school account: server intentionally inserted
        // nothing to protect against enumeration, so clear any stale local polling state.
        await clearPendingPasswordReset();
      }
      return;
    }

    await _savePendingResetMetadata(rpcResult, trimmed);
  }

  /// Subscribes to instant Realtime Broadcast updates when an admin approves or rejects
  /// the locally tracked pending password reset request.
  Future<void> subscribePendingResetBroadcast({
    required void Function() onStatusChanged,
  }) async {
    if (!_enableRealtime || _disposed) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final reqId = prefs.getString(_pendingResetIdKey)?.trim();
      if (reqId == null || reqId.isEmpty) {
        stopPendingResetBroadcast();
        return;
      }
      if (_pendingResetChannel != null && _subscribedPendingResetId == reqId) {
        return;
      }

      stopPendingResetBroadcast();
      _subscribedPendingResetId = reqId;
      final channel = _supabase.channel('pwd_reset_req_$reqId');
      _pendingResetChannel = channel;
      channel
          .onBroadcast(
            event: 'status_changed',
            callback: (_) => onStatusChanged(),
          )
          .subscribe();
    } catch (_) {
      // Non-fatal: periodic polling still checks pending reset status.
    }
  }

  /// Stops listening to the pending password reset broadcast channel.
  void stopPendingResetBroadcast() {
    final channel = _pendingResetChannel;
    _pendingResetChannel = null;
    _subscribedPendingResetId = null;
    if (channel != null) {
      try {
        unawaited(_supabase.removeChannel(channel));
      } catch (_) {}
    }
  }

  /// Change user password, update users.initial_password for admin dashboard, and alert admin
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final user = state.user;
    final email = user?.email ?? _supabase.auth.currentUser?.email;
    final userId = user?.id ?? _supabase.auth.currentUser?.id;

    if (email == null || userId == null) {
      throw 'user_not_connected';
    }

    // 1. Verify current password
    try {
      await _supabase.auth.signInWithPassword(
        email: email,
        password: currentPassword,
      );
    } on AuthException {
      throw 'current_password_incorrect';
    } catch (_) {
      throw 'current_password_incorrect';
    }

    // 2. Update Supabase Auth user password
    try {
      await _supabase.auth.updateUser(
        UserAttributes(password: newPassword),
      );
    } on AuthException catch (e) {
      if (e.message.toLowerCase().contains('weak') ||
          e.message.toLowerCase().contains('character') ||
          e.message.toLowerCase().contains('least') ||
          e.message.toLowerCase().contains('length')) {
        throw 'password_too_short';
      }
      throw 'password_update_failed';
    } catch (_) {
      throw 'password_update_failed';
    }

    // 3. Clear temporary initial_password in public.users (never store plaintext user passwords permanently)
    try {
      await _supabase.from('users').update({
        'initial_password': newPassword,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', userId);

      // Update in-memory user state
      if (state.user != null) {
        state = state.copyWith(
          user: state.user!.copyWith(initialPassword: newPassword),
        );
      }
    } catch (e) {
      debugPrint('AuthProvider: Failed to clear initial_password in users table: $e');
    }

    // 4. Alert the admin dashboard by logging into password_reset_requests
    try {
      await _supabase.from('password_reset_requests').insert({
        'user_id': userId,
        if (user?.schoolId != null && user!.schoolId!.isNotEmpty)
          'school_id': user.schoolId,
        'email': email,
        'full_name': user?.fullName ?? 'Élève',
        'status': 'approved',
        'admin_notes': 'Mot de passe modifié par l\'élève depuis l\'application (mis à jour dans la fiche élève)',
        'new_password_sent': true,
        'processed_at': DateTime.now().toIso8601String(),
      });
    } catch (alertError) {
      debugPrint('AuthProvider: Failed to notify password_reset_requests: $alertError');
    }
  }
}

// Helper providers
final currentUserProvider = Provider<UserModel?>((ref) {
  return ref.watch(authProvider).user;
});

final currentEnrollmentProvider = Provider<EnrollmentModel?>((ref) {
  return ref.watch(authProvider).enrollment;
});

final isAuthenticatedProvider = Provider<bool>((ref) {
  return ref.watch(authProvider).isAuthenticated;
});

final accessDeniedProvider = Provider<bool>((ref) {
  return ref.watch(authProvider).accessDenied;
});
