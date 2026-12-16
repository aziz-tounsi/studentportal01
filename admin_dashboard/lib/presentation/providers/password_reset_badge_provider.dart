import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'auth_provider.dart';

/// Resolves current admin's school_id when not already present on AuthState.
Future<String?> _fallbackAdminSchoolId(SupabaseClient supabase) async {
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

/// Provider for pending password reset count (cached across route switches; invalidated explicitly after processing).
final pendingPasswordResetCountProvider = FutureProvider<int>((ref) async {
  final supabase = Supabase.instance.client;
  final authSchoolId = ref.watch(authProvider.select((s) => s.user?.schoolId));

  try {
    final schoolId = authSchoolId ?? await _fallbackAdminSchoolId(supabase);
    if (schoolId == null) return 0;

    try {
      final response = await supabase
          .from('password_reset_requests')
          .select('id')
          .eq('status', 'pending')
          .or('school_id.eq.$schoolId,school_id.is.null');
      return (response as List).length;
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
