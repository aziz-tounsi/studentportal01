import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shimmer/shimmer.dart';

import 'package:student_portal/core/services/tenant_session_cleanup.dart';
import 'package:student_portal/data/services/offline_cache_service.dart';
import 'package:student_portal/presentation/screens/ai_chat/ai_chat_screen.dart';
import 'package:student_portal/presentation/screens/documents/documents_screen.dart';
import 'package:student_portal/presentation/widgets/skeleton_network_image.dart';

class _HangingHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) => Completer<HttpClientRequest>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Multi-Tenant Cache & Parsing Isolation', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await OfflineCacheService.instance.init();
      await OfflineCacheService.instance.clearAll();
    });

    test('Switching userId or schoolId immediately purges previous school cache', () async {
      final cache = OfflineCacheService.instance;

      await cache.bindSessionScope(userId: 'student-A', schoolId: 'school-1');
      await cache.setJson(
        'school_info',
        {'id': 'school-1', 'name': 'Lycee Carthage'},
        userId: 'student-A',
        schoolId: 'school-1',
      );
      await cache.setJson(
        'student_context_school-1_student-A',
        {'school_id': 'school-1', 'class_name': 'Terminale S1'},
        userId: 'student-A',
        schoolId: 'school-1',
      );

      expect(cache.getMap('school_info')?['name'], 'Lycee Carthage');

      // Reopen / switch to Student B from School 2
      cache.enforceSessionOwnerSync('student-B', schoolId: 'school-2');

      expect(cache.getMap('school_info'), isNull);
      expect(cache.has('school_info'), isFalse);
      expect(cache.getMap('student_context_school-1_student-A'), isNull);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('cache_school_info'), isNull);
      expect(prefs.getString('cache_owner_user_id'), 'student-B');
      expect(prefs.getString('cache_owner_school_id'), 'school-2');
    });

    test('Rejects and auto-purges legacy unwrapped cache entries', () async {
      SharedPreferences.setMockInitialValues({
        'cache_school_latest': jsonEncode({'id': 'school-other', 'name': 'Wrong School'}),
        'cache_documents_latest': jsonEncode([{'id': 'doc-1'}]),
      });
      await OfflineCacheService.instance.init();
      OfflineCacheService.instance.enforceSessionOwnerSync('student-A', schoolId: 'school-1');

      final cache = OfflineCacheService.instance;
      expect(cache.getMap('school_latest'), isNull);
      expect(cache.getListOfMaps('documents_latest'), isNull);
    });

    test('Null session on cold boot purges cached entries synchronously', () async {
      final cache = OfflineCacheService.instance;
      await cache.bindSessionScope(userId: 'student-A', schoolId: 'school-1');
      await cache.setJson('cached_user', {'id': 'student-A', 'school_id': 'school-1'});

      expect(cache.has('cached_user'), isTrue);

      TenantSessionCleanup.purgeSyncForMismatch();

      expect(cache.activeUserId, isNull);
      expect(cache.activeSchoolId, isNull);
      expect(cache.has('cached_user'), isFalse);
    });

    test('purgeAccountData removes user/school data while preserving device preferences', () async {
      SharedPreferences.setMockInitialValues({
        'app_locale': 'fr',
        'app_theme_mode': 'light',
        'biometric_lock_enabled': true,
        'cached_student_first_name_student-A': 'Amine',
        'read_announcements_ids_student-A': '["a1"]',
        'read_documents_ids_student-A': '["d1"]',
      });
      await OfflineCacheService.instance.init();
      await OfflineCacheService.instance.bindSessionScope(
        userId: 'student-A',
        schoolId: 'school-1',
      );
      await OfflineCacheService.instance.setJson('announcements_school-1', [{'id': 'a1'}]);

      await TenantSessionCleanup.purgeAccountData(
        previousUserId: 'student-A',
        revokePushToken: false,
        preserveDevicePreferences: true,
      );

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_locale'), 'fr');
      expect(prefs.getString('app_theme_mode'), 'light');
      expect(prefs.getBool('biometric_lock_enabled'), isTrue);
      expect(prefs.getString('cached_student_first_name_student-A'), isNull);
      expect(prefs.getString('read_announcements_ids_student-A'), isNull);
      expect(prefs.getString('read_documents_ids_student-A'), isNull);
      expect(OfflineCacheService.instance.has('announcements_school-1'), isFalse);
    });

    test('parseVisibleStudentDocuments strictly drops documents from other schools', () {
      final rows = [
        {
          'id': 'doc-school-1',
          'school_id': 'school-1',
          'title': 'Cours Maths',
          'file_name': 'maths.pdf',
          'file_url': 'https://example.com/maths.pdf',
          'file_type': 'pdf',
          'is_published': true,
          'created_at': '2026-01-10T10:00:00Z',
        },
        {
          'id': 'doc-school-2',
          'school_id': 'school-2',
          'title': 'Autre Ecole Secret',
          'file_name': 'secret.pdf',
          'file_url': 'https://example.com/secret.pdf',
          'file_type': 'pdf',
          'is_published': true,
          'created_at': '2026-01-11T10:00:00Z',
        },
      ];

      final visible = parseVisibleStudentDocuments(
        rows,
        userId: 'student-A',
        classId: 'class-1',
        schoolId: 'school-1',
      );

      expect(visible.length, 1);
      expect(visible.first.id, 'doc-school-1');
      expect(visible.first.schoolId, 'school-1');
    });
  });

  group('SkeletonNetworkImage Widget Tests', () {
    testWidgets('shows animated shimmer skeleton from frame 0 while image is pending', (tester) async {
      await HttpOverrides.runZoned(() async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SkeletonNetworkImage(
                imageUrl: 'https://example.com/attachment.jpg',
                placeholderHeight: 160,
                showPlaceholderIcon: true,
              ),
            ),
          ),
        );

        expect(find.byKey(const ValueKey('skeleton_image_placeholder')), findsOneWidget);
        expect(find.byType(Shimmer), findsOneWidget);
        expect(find.byIcon(Icons.image_outlined), findsOneWidget);

        final box = tester.getSize(find.byKey(const ValueKey('skeleton_image_placeholder')));
        expect(box.height, 160);
        expect(box.width, greaterThan(0));
      }, createHttpClient: (_) => _HangingHttpClient());
    });
  });

  group('ChatBubbleEntranceWrapper Animation Tests', () {
    final wrapperFinder = find.byType(ChatBubbleEntranceWrapper);
    final transformFinder = find.descendant(
      of: wrapperFinder,
      matching: find.byType(Transform),
    );
    final translationFinder = find.descendant(
      of: wrapperFinder,
      matching: find.byType(FractionalTranslation),
    );

    testWidgets('user message grows from bottomRight (right side) with overshoot bounce', (tester) async {
      var completed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ChatBubbleEntranceWrapper(
                isUser: true,
                animate: true,
                onCompleted: () => completed = true,
                child: const SizedBox(
                  width: 180,
                  height: 50,
                  child: Text('Bonjour Timo'),
                ),
              ),
            ),
          ),
        ),
      );

      final initialTransform = tester.widget<Transform>(transformFinder);
      expect(initialTransform.alignment, Alignment.bottomRight);
      expect(initialTransform.transform.storage[0], lessThan(0.3));

      final initialTranslation = tester.widget<FractionalTranslation>(translationFinder);
      expect(initialTranslation.translation.dx, greaterThan(0.05));

      // Advance into overshoot phase (~280ms of 520ms)
      await tester.pump(const Duration(milliseconds: 280));
      final overshootTransform = tester.widget<Transform>(transformFinder);
      expect(overshootTransform.transform.storage[0], greaterThan(1.0));

      // Complete full bounce curve
      await tester.pumpAndSettle();
      expect(completed, isTrue);
      final finalTransform = tester.widget<Transform>(transformFinder);
      expect(finalTransform.transform.storage[0], closeTo(1.0, 0.001));
      final finalTranslation = tester.widget<FractionalTranslation>(translationFinder);
      expect(finalTranslation.translation, Offset.zero);
    });

    testWidgets('AI message grows from bottomLeft (left side) with overshoot bounce', (tester) async {
      var completed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ChatBubbleEntranceWrapper(
                isUser: false,
                animate: true,
                onCompleted: () => completed = true,
                child: const SizedBox(
                  width: 220,
                  height: 70,
                  child: Text('Voici ta reponse'),
                ),
              ),
            ),
          ),
        ),
      );

      final initialTransform = tester.widget<Transform>(transformFinder);
      expect(initialTransform.alignment, Alignment.bottomLeft);
      expect(initialTransform.transform.storage[0], lessThan(0.3));

      final initialTranslation = tester.widget<FractionalTranslation>(translationFinder);
      expect(initialTranslation.translation.dx, lessThan(-0.05));

      await tester.pump(const Duration(milliseconds: 280));
      final overshootTransform = tester.widget<Transform>(transformFinder);
      expect(overshootTransform.transform.storage[0], greaterThan(1.0));

      await tester.pumpAndSettle();
      expect(completed, isTrue);
      final finalTransform = tester.widget<Transform>(transformFinder);
      expect(finalTransform.transform.storage[0], closeTo(1.0, 0.001));
    });

    testWidgets('history message with animate: false renders directly without entrance animation', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ChatBubbleEntranceWrapper(
              isUser: true,
              animate: false,
              child: Text('Historique'),
            ),
          ),
        ),
      );

      expect(find.text('Historique'), findsOneWidget);
      expect(translationFinder, findsNothing);
    });
  });
}
