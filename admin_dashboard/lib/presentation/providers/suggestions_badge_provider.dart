import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'auth_provider.dart';
import 'password_reset_badge_provider.dart';

bool isUnreadSuggestionRecord(Map<dynamic, dynamic> row) {
  final type = row['suggestion_type']?.toString().toLowerCase() ?? '';
  final subject = (row['subject'] ?? row['title'] ?? '').toString();
  final content = (row['content'] ?? row['body'] ?? row['message'] ?? '').toString();
  if (type == 'bug_report' || type == 'bug') return false;
  if (subject.contains('[BUG REPORT') || content.contains('[BUG REPORT')) {
    return false;
  }

  if (row['is_read'] == true) return false;
  final status = (row['status']?.toString() ?? '').toLowerCase();
  if (status == 'replied' || status == 'resolved' || status == 'closed') {
    return false;
  }
  return true;
}

class LivePendingSuggestionsCountNotifier extends Notifier<int?> {
  @override
  int? build() {
    ref.watch(authTenantProvider);
    return null;
  }

  void setCount(int? count) {
    state = count;
  }
}

final livePendingSuggestionsCountProvider =
    NotifierProvider<LivePendingSuggestionsCountNotifier, int?>(
  LivePendingSuggestionsCountNotifier.new,
);

/// Counts unread/unreplied student suggestions for the active tenant school.
final pendingSuggestionsCountProvider = FutureProvider<int>((ref) async {
  final tenant = ref.watch(authTenantProvider);
  if (!tenant.isAuthenticated) return 0;

  final supabase = Supabase.instance.client;
  try {
    final schoolId = tenant.schoolId ?? await resolveAdminSchoolId(supabase);
    if (schoolId == null || schoolId.isEmpty) return 0;

    final rows = await supabase
        .from('suggestions')
        .select('id, status, is_read, suggestion_type, subject, title, content, body, message')
        .eq('school_id', schoolId);

    final count = (rows as List)
        .whereType<Map>()
        .where(isUnreadSuggestionRecord)
        .length;

    Future.microtask(() {
      if (ref.mounted) {
        ref.read(livePendingSuggestionsCountProvider.notifier).setCount(count);
      }
    });
    return count;
  } catch (e) {
    debugPrint('Error fetching pending suggestions count: $e');
    return 0;
  }
});
