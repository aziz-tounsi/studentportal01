import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../presentation/providers/auth_provider.dart';

/// In-memory cache & resolver for the signed-in user's `school_id` and active
/// `users` lookup, avoiding redundant `users` network round-trips on every
/// screen / provider load.
class SchoolContext {
  SchoolContext._();

  static String? _cachedUserId;
  static String? _cachedSchoolId;
  static Future<String?>? _inFlightLookup;

  /// Clears cached school context (e.g. on sign-out).
  static void clearCache() {
    _cachedUserId = null;
    _cachedSchoolId = null;
    _inFlightLookup = null;
  }

  /// Resolves the current user's `school_id` without unnecessary DB round-trips.
  /// Returns `null` if the user has no `school_id` or is not signed in.
  static Future<String?> resolveSchoolIdNullable(
    SupabaseClient client, [
    Ref? ref,
  ]) async {
    final user = client.auth.currentUser;
    if (user == null) {
      clearCache();
      return null;
    }

    if (ref != null) {
      final authState = ref.read(authProvider);
      if (!authState.isAuthenticated || authState.user == null) {
        if (_cachedUserId != user.id) {
          clearCache();
        }
      } else {
        final authSchoolId = authState.user?.schoolId;
        if (authSchoolId != null && authSchoolId.isNotEmpty) {
          _cachedUserId = user.id;
          _cachedSchoolId = authSchoolId;
          return authSchoolId;
        }
        // Auth state is authenticated with a different or cleared school: drop stale cache
        if (_cachedUserId == user.id) {
          _cachedSchoolId = null;
        }
      }
    }

    if (_cachedUserId == user.id &&
        _cachedSchoolId != null &&
        _cachedSchoolId!.isNotEmpty) {
      return _cachedSchoolId;
    }

    if (_cachedUserId != user.id) {
      _cachedUserId = user.id;
      _cachedSchoolId = null;
      _inFlightLookup = null;
    }

    return _inFlightLookup ??= () async {
      try {
        final profile = await client
            .from('users')
            .select('school_id')
            .eq('id', user.id)
            .maybeSingle();
        final schoolId = profile?['school_id']?.toString();
        if (schoolId != null && schoolId.isNotEmpty) {
          _cachedUserId = user.id;
          _cachedSchoolId = schoolId;
          return schoolId;
        }
        return null;
      } finally {
        _inFlightLookup = null;
      }
    }();
  }

  /// Resolves the current user's non-null `school_id` or throws if missing.
  static Future<String> resolveSchoolId(
    SupabaseClient client, [
    Ref? ref,
  ]) async {
    final schoolId = await resolveSchoolIdNullable(client, ref);
    if (schoolId == null || schoolId.isEmpty) {
      throw Exception('school_id manquant pour l\'utilisateur');
    }
    return schoolId;
  }

  /// Convenience resolver for Flutter widgets using [WidgetRef].
  static Future<String?> resolveForWidget(
    SupabaseClient client,
    WidgetRef ref,
  ) async {
    final tenantSchoolId = ref.read(authTenantProvider).schoolId;
    if (tenantSchoolId != null && tenantSchoolId.isNotEmpty) {
      final user = client.auth.currentUser;
      if (user != null) {
        _cachedUserId = user.id;
        _cachedSchoolId = tenantSchoolId;
      }
      return tenantSchoolId;
    }
    return resolveSchoolIdNullable(client);
  }
}
