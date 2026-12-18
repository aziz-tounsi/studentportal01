import 'package:flutter_test/flutter_test.dart';
import 'package:admin_dashboard/presentation/providers/suggestions_badge_provider.dart';

void main() {
  group('isUnreadSuggestionRecord', () {
    test('counts unread pending student suggestions', () {
      expect(
        isUnreadSuggestionRecord({
          'id': '1',
          'is_read': false,
          'status': 'pending',
          'suggestion_type': 'general',
          'subject': 'Idée cantine',
          'content': 'Ajouter plus de tables',
        }),
        isTrue,
      );
    });

    test('excludes read, replied, resolved, and closed suggestions', () {
      expect(
        isUnreadSuggestionRecord({
          'id': '2',
          'is_read': true,
          'status': 'pending',
        }),
        isFalse,
      );
      for (final status in ['replied', 'resolved', 'closed']) {
        expect(
          isUnreadSuggestionRecord({
            'id': '3',
            'is_read': false,
            'status': status,
          }),
          isFalse,
        );
      }
    });

    test('excludes bug reports from school suggestions badge', () {
      expect(
        isUnreadSuggestionRecord({
          'id': '4',
          'is_read': false,
          'status': 'pending',
          'suggestion_type': 'bug_report',
          'subject': 'Crash',
        }),
        isFalse,
      );
      expect(
        isUnreadSuggestionRecord({
          'id': '5',
          'is_read': false,
          'status': 'pending',
          'suggestion_type': 'general',
          'subject': '[BUG REPORT] Crash',
        }),
        isFalse,
      );
    });
  });
}
