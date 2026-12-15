import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'platform_provider.dart';

final consoleAuthProvider =
    NotifierProvider<ConsoleAuthNotifier, ConsoleAuthState>(ConsoleAuthNotifier.new);

class ConsoleAuthState {
  final bool isLoading;
  final bool isInitialized;
  final bool isAuthenticated;
  final Map<String, dynamic>? user;
  final String? errorMessage;

  ConsoleAuthState({
    this.isLoading = false,
    this.isInitialized = false,
    this.isAuthenticated = false,
    this.user,
    this.errorMessage,
  });

  ConsoleAuthState copyWith({
    bool? isLoading,
    bool? isInitialized,
    bool? isAuthenticated,
    Map<String, dynamic>? user,
    String? errorMessage,
  }) {
    return ConsoleAuthState(
      isLoading: isLoading ?? this.isLoading,
      isInitialized: isInitialized ?? this.isInitialized,
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      user: user ?? this.user,
      errorMessage: errorMessage,
    );
  }
}

class ConsoleAuthNotifier extends Notifier<ConsoleAuthState> {
  SupabaseClient get _supabase => Supabase.instance.client;
  ConsoleAuthState _currentState = ConsoleAuthState();
  String? _pendingAuthError;
  Future<void>? _loadUserDataFuture;

  void _setState(ConsoleAuthState newState) {
    _currentState = newState;
    try {
      state = newState;
    } catch (_) {}
  }

  @override
  ConsoleAuthState build() {
    final user = _supabase.auth.currentUser;
    _currentState = ConsoleAuthState(
      isLoading: user != null,
      isInitialized: user == null,
      isAuthenticated: false,
      user: null,
    );
    _init();
    return _currentState;
  }

  void _init() {
    _supabase.auth.onAuthStateChange.listen((data) {
      if (data.event == AuthChangeEvent.signedIn ||
          data.event == AuthChangeEvent.initialSession) {
        _loadUserData();
      } else if (data.event == AuthChangeEvent.signedOut) {
        final err = _pendingAuthError;
        _pendingAuthError = null;
        _setState(ConsoleAuthState(
          isInitialized: true,
          isAuthenticated: false,
          errorMessage: err,
        ));
      }
    });

    if (_supabase.auth.currentSession != null) {
      _loadUserData();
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

  Future<void> _rejectWithError(String rejectMessage) async {
    _pendingAuthError = rejectMessage;
    try {
      await _supabase.auth.signOut(scope: SignOutScope.local);
    } catch (_) {}
    _pendingAuthError = null;
    _setState(ConsoleAuthState(
      isLoading: false,
      isInitialized: true,
      isAuthenticated: false,
      user: null,
      errorMessage: rejectMessage,
    ));
  }

  Future<void> _performLoadUserData() async {
    final user = _supabase.auth.currentUser;
    if (user == null) {
      _setState(ConsoleAuthState(
        isInitialized: true,
        isAuthenticated: false,
        errorMessage: _pendingAuthError ?? _currentState.errorMessage,
      ));
      return;
    }
    try {
      Map<String, dynamic>? resp;
      try {
        resp = await _supabase
            .from('users')
            .select('id, full_name, email, role')
            .eq('id', user.id)
            .maybeSingle();
      } catch (queryErr) {
        // If security_pre_request_guard raises PT401, check whitelisted status RPC
        try {
          final status = await _supabase.rpc('check_user_access_status');
          if (status is Map) {
            final reason = status['reason']?.toString();
            if (reason == 'user_not_found') {
              await _rejectWithError(
                'Accès refusé : aucun profil Super Admin trouvé dans public.users pour ${user.email ?? user.id}.',
              );
              return;
            }
            if (reason == 'user_suspended') {
              await _rejectWithError('Accès refusé : ce compte utilisateur est suspendu.');
              return;
            }
          }
        } catch (_) {}
        rethrow;
      }

      final role = resp?['role']?.toString();
      if (resp == null || role != 'super_admin') {
        final rejectMessage = resp == null
            ? 'Accès refusé : aucun profil Super Admin trouvé dans public.users pour ${user.email ?? user.id}.'
            : 'Accès refusé : un compte Super Admin (super_admin) est requis (rôle actuel : ${role ?? 'inconnu'}).';
        await _rejectWithError(rejectMessage);
        return;
      }

      _setState(_currentState.copyWith(
        isLoading: false,
        isInitialized: true,
        isAuthenticated: true,
        user: resp,
        errorMessage: null,
      ));
      ref.read(platformProvider.notifier).loadAll();
    } catch (e) {
      await _rejectWithError('Impossible de vérifier les droits Super Admin : $e');
    }
  }

  Future<bool> signIn(String email, String password) async {
    _pendingAuthError = null;
    _setState(_currentState.copyWith(isLoading: true, errorMessage: null));
    try {
      await _supabase.auth.signInWithPassword(email: email, password: password);
      await _loadUserData();
      return _currentState.isAuthenticated;
    } on AuthException catch (e) {
      _setState(
          _currentState.copyWith(isLoading: false, isInitialized: true, errorMessage: e.message));
      return false;
    } catch (e) {
      _setState(_currentState.copyWith(
          isLoading: false, isInitialized: true, errorMessage: e.toString()));
      return false;
    }
  }

  Future<void> signOut({bool global = false}) async {
    _pendingAuthError = null;
    try {
      await _supabase.auth.signOut(
        scope: global ? SignOutScope.global : SignOutScope.local,
      );
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    } catch (_) {}
    _setState(ConsoleAuthState(isInitialized: true, isAuthenticated: false));
  }
}
