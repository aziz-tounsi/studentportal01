import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/utils/error_messages.dart';
import '../../data/models/user_model.dart';

final authProvider = NotifierProvider<AuthNotifier, AdminAuthState>(AuthNotifier.new);

class AdminAuthState {
  final bool isLoading;
  final bool isAuthenticated;
  final UserModel? user;
  final String? errorMessage;
  final bool accessDenied;
  final String? schoolSubscriptionStatus;
  final bool schoolIsActive;

  bool get isSchoolSuspended =>
      !schoolIsActive || schoolSubscriptionStatus == 'suspended';

  AdminAuthState({
    this.isLoading = false,
    this.isAuthenticated = false,
    this.user,
    this.errorMessage,
    this.accessDenied = false,
    this.schoolSubscriptionStatus,
    this.schoolIsActive = true,
  });

  AdminAuthState copyWith({
    bool? isLoading,
    bool? isAuthenticated,
    UserModel? user,
    String? errorMessage,
    bool? accessDenied,
    String? schoolSubscriptionStatus,
    bool? schoolIsActive,
  }) {
    return AdminAuthState(
      isLoading: isLoading ?? this.isLoading,
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      user: user ?? this.user,
      errorMessage: errorMessage,
      accessDenied: accessDenied ?? this.accessDenied,
      schoolSubscriptionStatus:
          schoolSubscriptionStatus ?? this.schoolSubscriptionStatus,
      schoolIsActive: schoolIsActive ?? this.schoolIsActive,
    );
  }
}

class AuthNotifier extends Notifier<AdminAuthState> {
  @override
  AdminAuthState build() {
    _init();
    return AdminAuthState();
  }

  SupabaseClient get _supabase => Supabase.instance.client;
  RealtimeChannel? _schoolChannel;
  RealtimeChannel? _subChannel;
  Future<void>? _loadUserDataFuture;
  String? _pendingAuthError;

  void _init() {
    _supabase.auth.onAuthStateChange.listen((data) {
      if (data.event == AuthChangeEvent.signedIn) {
        _loadUserData();
      } else if (data.event == AuthChangeEvent.signedOut) {
        _schoolChannel?.unsubscribe();
        _subChannel?.unsubscribe();
        final err = _pendingAuthError;
        final denied = _pendingAccessDenied;
        _pendingAuthError = null;
        _pendingAccessDenied = false;
        state = AdminAuthState(
          errorMessage: err,
          accessDenied: denied,
        );
      }
    });
    if (_supabase.auth.currentSession != null) _loadUserData();
  }

  void _subscribeToSchoolChanges(String schoolId) {
    _schoolChannel?.unsubscribe();
    _subChannel?.unsubscribe();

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
            final bool isSuspended = !isActive || status == 'suspended' || status == 'inactive';
            state = state.copyWith(
              schoolIsActive: !isSuspended,
              schoolSubscriptionStatus: isSuspended ? 'suspended' : state.schoolSubscriptionStatus,
            );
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
            final bool isSuspended = status == 'suspended';
            state = state.copyWith(
              schoolSubscriptionStatus: status,
              schoolIsActive: isSuspended ? false : state.schoolIsActive,
            );
          },
        )
        .subscribe();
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

  bool _pendingAccessDenied = false;

  Future<void> _signOutWithMessage(String message, {bool accessDenied = false}) async {
    _pendingAuthError = message;
    _pendingAccessDenied = accessDenied;
    try {
      await _supabase.auth.signOut(scope: SignOutScope.local);
    } catch (_) {}
    _pendingAuthError = null;
    _pendingAccessDenied = false;
    state = AdminAuthState(
      isLoading: false,
      isAuthenticated: false,
      accessDenied: accessDenied,
      errorMessage: message,
    );
  }

  Future<void> _performLoadUserData() async {
    final authUser = _supabase.auth.currentUser;
    final userId = authUser?.id;
    if (userId == null) return;
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      Map<String, dynamic>? resp;
      try {
        resp = await _supabase.from('users').select().eq('id', userId).maybeSingle();
      } catch (_) {
        // Fallback via whitelisted RPCs when security_pre_request_guard blocks direct SELECT (PT401)
        try {
          final rpcUser = await _supabase.rpc('get_current_user_data');
          if (rpcUser is Map) {
            resp = Map<String, dynamic>.from(rpcUser);
          }
        } catch (_) {}

        if (resp == null) {
          try {
            final status = await _supabase.rpc('check_user_access_status');
            if (status is Map) {
              final reason = status['reason']?.toString();
              if (reason == 'school_suspended') {
                state = AdminAuthState(
                  isLoading: false,
                  isAuthenticated: true,
                  schoolIsActive: false,
                  schoolSubscriptionStatus: 'suspended',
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

      // Check master SaaS school subscription & active kill-switch
      String? subStatus = 'active';
      bool schoolIsActive = true;
      if (user.schoolId != null) {
        _subscribeToSchoolChanges(user.schoolId!);

        // Tier 1: Authoritative check_user_access_status RPC
        try {
          final accessCheck = await _supabase.rpc('check_user_access_status');
          if (accessCheck != null && accessCheck is Map) {
            final isLocked = accessCheck['is_locked'] == true;
            final reason = accessCheck['reason']?.toString();
            if (isLocked && (reason == 'school_suspended' || reason == 'user_suspended')) {
              schoolIsActive = false;
              subStatus = 'suspended';
            }
          }
        } catch (_) {}

        // Tier 2: Authoritative check_school_active_status RPC
        try {
          final schoolCheck = await _supabase.rpc(
            'check_school_active_status',
            params: {'p_school_id': user.schoolId},
          );
          if (schoolCheck != null && schoolCheck is Map) {
            final isSuspended = schoolCheck['is_suspended'] == true;
            if (isSuspended) {
              schoolIsActive = false;
              subStatus = 'suspended';
            }
          }
        } catch (_) {}

        // Tier 3: Direct schools query (isolated from join errors)
        try {
          final schoolRow = await _supabase
              .from('schools')
              .select('id, is_active, status')
              .eq('id', user.schoolId!)
              .maybeSingle();
          if (schoolRow != null) {
            final bool act = (schoolRow['is_active'] as bool?) ?? true;
            final String? st = schoolRow['status']?.toString();
            if (!act || st == 'suspended' || st == 'inactive') {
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
              .eq('school_id', user.schoolId!)
              .order('created_at', ascending: false)
              .limit(1)
              .maybeSingle();
          if (subRow != null) {
            final st = subRow['status']?.toString();
            if (st != null) {
              subStatus = st;
              if (st == 'suspended') {
                schoolIsActive = false;
              }
            }
          }
        } catch (_) {}
      }

      state = state.copyWith(
        isLoading: false,
        isAuthenticated: true,
        user: user,
        errorMessage: null,
        accessDenied: false,
        schoolSubscriptionStatus: subStatus,
        schoolIsActive: schoolIsActive,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: UserFriendlyError.format(
          e,
          fallback: 'Unable to load your account right now. Please try again.',
        ),
      );
    }
  }

  Future<bool> checkSchoolStatus() async {
    final schoolId = state.user?.schoolId;
    if (schoolId == null) return true;

    try {
      bool schoolIsActive = true;
      String? subStatus = 'active';

      // 1. Authoritative check_user_access_status RPC
      try {
        final accessCheck = await _supabase.rpc('check_user_access_status');
        if (accessCheck != null && accessCheck is Map) {
          final isLocked = accessCheck['is_locked'] == true;
          final reason = accessCheck['reason']?.toString();
          if (isLocked && (reason == 'school_suspended' || reason == 'user_suspended')) {
            schoolIsActive = false;
            subStatus = 'suspended';
          }
        }
      } catch (_) {}

      // 2. Authoritative check_school_active_status RPC
      try {
        final schoolCheck = await _supabase.rpc(
          'check_school_active_status',
          params: {'p_school_id': schoolId},
        );
        if (schoolCheck != null && schoolCheck is Map) {
          final isSuspended = schoolCheck['is_suspended'] == true;
          if (isSuspended) {
            schoolIsActive = false;
            subStatus = 'suspended';
          }
        }
      } catch (_) {}

      // 3. Direct schools query
      try {
        final schoolRow = await _supabase
            .from('schools')
            .select('id, is_active, status')
            .eq('id', schoolId)
            .maybeSingle();

        if (schoolRow != null) {
          final bool act = (schoolRow['is_active'] as bool?) ?? true;
          final String? st = schoolRow['status']?.toString();
          if (!act || st == 'suspended' || st == 'inactive') {
            schoolIsActive = false;
            subStatus = 'suspended';
          }
        } else {
          schoolIsActive = false;
          subStatus = 'suspended';
        }
      } catch (_) {}

      // 4. Direct subscription query
      try {
        final subRow = await _supabase
            .from('school_subscriptions')
            .select('status')
            .eq('school_id', schoolId)
            .order('created_at', ascending: false)
            .limit(1)
            .maybeSingle();
        if (subRow != null) {
          final st = subRow['status']?.toString();
          if (st != null) {
            subStatus = st;
            if (st == 'suspended') {
              schoolIsActive = false;
            }
          }
        }
      } catch (_) {}

      final isSuspended = !schoolIsActive || subStatus == 'suspended';
      state = state.copyWith(
        schoolIsActive: !isSuspended,
        schoolSubscriptionStatus: subStatus,
      );
      return !isSuspended;
    } catch (_) {
      return !state.isSchoolSuspended;
    }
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
    state = state.copyWith(isLoading: true, errorMessage: null, accessDenied: false);
    try {
      await _supabase.auth.signInWithPassword(email: email, password: password);
      await _loadUserData();
      return state.isAuthenticated;
    } on AuthException catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: UserFriendlyError.format(
          e,
          fallback: 'Unable to sign in. Please check your credentials and try again.',
        ),
      );
      return false;
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: UserFriendlyError.format(
          e,
          fallback: 'Unable to sign in right now. Please try again.',
        ),
      );
      return false;
    }
  }

  Future<void> signOut({bool global = false}) async {
    _schoolChannel?.unsubscribe();
    _subChannel?.unsubscribe();
    try {
      await _supabase.auth.signOut(
        scope: global ? SignOutScope.global : SignOutScope.local,
      );
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    } catch (_) {}
    state = AdminAuthState();
  }

  void clearError() { state = state.copyWith(errorMessage: null, accessDenied: false); }
}