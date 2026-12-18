import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'auth_provider.dart';

/// Resolves current admin's school_id when not already present on AuthState.
Future<String?> resolveAdminSchoolId(SupabaseClient supabase) async {
  try {
    final user = supabase.auth.currentUser;
    if (user == null) return null;
    final profile = await supabase
        .from('users')
        .select('school_id')
        .eq('id', user.id)
        .maybeSingle();
    return profile?['school_id'] as String?;
  } catch (e) {
    debugPrint('Error getting admin school_id: $e');
    return null;
  }
}

/// Instant optimistic count updated directly by Realtime WebSocket Broadcasts
/// so the sidebar badge updates on the exact arrival frame without waiting for HTTP refetch.
class LivePendingResetCountNotifier extends Notifier<int?> {
  @override
  int? build() {
    ref.watch(authTenantProvider);
    return null;
  }

  void setCount(int? count) {
    state = count;
  }
}

final livePendingResetCountProvider =
    NotifierProvider<LivePendingResetCountNotifier, int?>(
  LivePendingResetCountNotifier.new,
);

/// Provider for pending password reset count (updated live via Realtime Broadcast & PostgresChanges).
final pendingPasswordResetCountProvider = FutureProvider<int>((ref) async {
  final tenant = ref.watch(authTenantProvider);
  if (!tenant.isAuthenticated) return 0;

  final supabase = Supabase.instance.client;
  final authSchoolId = tenant.schoolId;

  try {
    final schoolId = authSchoolId ?? await resolveAdminSchoolId(supabase);
    if (schoolId == null) return 0;

    try {
      final response = await supabase
          .from('password_reset_requests')
          .select('id')
          .eq('status', 'pending')
          .eq('school_id', schoolId);
      final count = (response as List).length;
      Future.microtask(() {
        if (ref.mounted) {
          ref.read(livePendingResetCountProvider.notifier).setCount(count);
        }
      });
      return count;
    } catch (_) {
      final schoolUsers = await supabase
          .from('users')
          .select('id')
          .eq('school_id', schoolId);
      final userIds = (schoolUsers as List)
          .map((u) => u['id'] as String?)
          .whereType<String>()
          .toList();
      if (userIds.isEmpty) return 0;

      final response = await supabase
          .from('password_reset_requests')
          .select('id')
          .eq('status', 'pending')
          .inFilter('user_id', userIds);
      return (response as List).length;
    }
  } catch (e) {
    debugPrint('Error fetching pending count: $e');
    return 0;
  }
});

/// Provider for password reset requests - strictly tenant-isolated.
final passwordResetRequestsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final tenant = ref.watch(authTenantProvider);
  if (!tenant.isAuthenticated) return [];

  final supabase = Supabase.instance.client;
  final authSchoolId = tenant.schoolId;

  try {
    final schoolId = authSchoolId ?? await resolveAdminSchoolId(supabase);
    if (schoolId == null) return [];

    debugPrint('Fetching password reset requests for school $schoolId...');

    try {
      final response = await supabase
          .from('password_reset_requests')
          .select('*')
          .eq('school_id', schoolId)
          .order('requested_at', ascending: false);
      return (response as List).cast<Map<String, dynamic>>();
    } catch (_) {
      final schoolUsers = await supabase
          .from('users')
          .select('id')
          .eq('school_id', schoolId);
      final userIds = (schoolUsers as List)
          .map((u) => u['id'] as String?)
          .whereType<String>()
          .toList();
      if (userIds.isEmpty) return [];

      final response = await supabase
          .from('password_reset_requests')
          .select('*')
          .inFilter('user_id', userIds)
          .order('requested_at', ascending: false);
      return (response as List).cast<Map<String, dynamic>>();
    }
  } catch (e) {
    debugPrint('Error fetching password reset requests: $e');
    return [];
  }
});
