import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

import 'package:student_portal/core/network/security_trace_http_client.dart';
import 'package:student_portal/data/models/document_model.dart';
import 'package:student_portal/main.dart' show AccessLockedScreen;
import 'package:student_portal/presentation/providers/auth_provider.dart';

void main() {
  group('AccessLockedScreen reload button layout', () {
    testWidgets('Reload button text and icon are horizontally centered in idle and loading states',
        (WidgetTester tester) async {
      final completer = Completer<bool>();
      await tester.pumpWidget(
        MaterialApp(
          home: AccessLockedScreen(
            isSchoolSuspended: false,
            onRefresh: () => completer.future,
          ),
        ),
      );

      final btnFinder = find.byType(ElevatedButton);
      final idleTextFinder = find.text('Vérifier mon accès');
      final idleIconFinder = find.byIcon(Icons.refresh_rounded);
      expect(btnFinder, findsOneWidget);
      expect(idleTextFinder, findsOneWidget);
      expect(idleIconFinder, findsOneWidget);

      final btnRect = tester.getRect(btnFinder);
      final rowContentLeft = tester.getTopLeft(idleIconFinder).dx;
      final rowContentRight = tester.getTopRight(idleTextFinder).dx;
      final contentCenterX = (rowContentLeft + rowContentRight) / 2;
      expect((contentCenterX - btnRect.center.dx).abs(), lessThan(2.0));

      final textCenterY = tester.getCenter(idleTextFinder).dy;
      expect((textCenterY - btnRect.center.dy).abs(), lessThan(2.0));

      await tester.tap(btnFinder);
      await tester.pump();

      final loadingTextFinder = find.text('Vérification en cours...');
      expect(loadingTextFinder, findsOneWidget);
      final loadingTextCenterY = tester.getCenter(loadingTextFinder).dy;
      expect((loadingTextCenterY - btnRect.center.dy).abs(), lessThan(2.0));
      expect(tester.takeException(), isNull);

      completer.complete(false);
      await tester.pump();
      expect(find.text('Votre compte est toujours suspendu par l\'administration.'), findsOneWidget);
    });

    testWidgets('AccessLockedScreen runs onSilentRefresh periodically and cancels cleanly on dispose',
        (WidgetTester tester) async {
      int silentCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: AccessLockedScreen(
            isSchoolSuspended: true,
            onRefresh: () async => false,
            onSilentRefresh: () async {
              silentCalls++;
              return false;
            },
          ),
        ),
      );

      await tester.pump(const Duration(seconds: 9));
      expect(silentCalls, greaterThanOrEqualTo(1));

      // Dispose cleanly without pending timer failures
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    test('AuthState defaults accessVerified to false and tracks suspension lock accurately', () {
      final initial = AuthState();
      expect(initial.accessVerified, isFalse);
      expect(initial.isAccessLocked, isFalse);

      final locked = initial.copyWith(
        isAuthenticated: true,
        schoolSuspended: true,
        accessVerified: true,
      );
      expect(locked.isAccessLocked, isTrue);
      expect(locked.accessVerified, isTrue);
    });
  });

  group('Suspension & session revocation detection', () {
    test('SecurityTraceHttpClient.isRevocationResponseBody matches pre-request rejections', () {
      expect(
        SecurityTraceHttpClient.isRevocationResponseBody(
          '{"code":"P0001","message":"401: Unauthorized - Session has been revoked or school subscription is inactive."}',
        ),
        isTrue,
      );
      expect(
        SecurityTraceHttpClient.isRevocationResponseBody(
          '{"code":"P0001","message":"401: Unauthorized - Session has been terminated by an administrator."}',
        ),
        isTrue,
      );
      expect(
        SecurityTraceHttpClient.isRevocationResponseBody(
          '{"code":"PT401","message":"Unauthorized"}',
        ),
        isTrue,
      );
      expect(
        SecurityTraceHttpClient.isRevocationResponseBody(
          '{"code":"23505","message":"duplicate key value violates unique constraint"}',
        ),
        isFalse,
      );
    });

    test('SecurityTraceHttpClient.send triggers onForceDisconnect on HTTP 400 P0001 and preserves response body', () async {
      String? capturedReason;
      const expectedBody =
          '{"code":"P0001","details":null,"hint":null,"message":"401: Unauthorized - Session has been revoked or school subscription is inactive."}';

      final inner = MockClient((request) async {
        return http.Response(
          expectedBody,
          400,
          headers: {'content-type': 'application/json'},
        );
      });

      final client = SecurityTraceHttpClient(
        appSurface: 'student_portal',
        innerClient: inner,
        onForceDisconnect: (reason) => capturedReason = reason,
      );

      final streamed = await client.send(
        http.Request('GET', Uri.parse('https://example.supabase.co/rest/v1/users?id=eq.123')),
      );
      final body = await streamed.stream.bytesToString();

      expect(streamed.statusCode, 400);
      expect(body, expectedBody);
      expect(capturedReason, isNotNull);
      expect(capturedReason, contains('revocation guard error'));
    });

    test('SecurityTraceHttpClient.send triggers onForceDisconnect on HTTP 401/403', () async {
      final reasons = <String>[];
      final inner = MockClient((request) async {
        return http.Response(jsonEncode({'message': 'Unauthorized'}), 401);
      });

      final client = SecurityTraceHttpClient(
        appSurface: 'student_portal',
        innerClient: inner,
        onForceDisconnect: reasons.add,
      );

      final streamed = await client.send(
        http.Request('POST', Uri.parse('https://example.supabase.co/rest/v1/rpc/check_user_access_status')),
      );

      expect(streamed.statusCode, 401);
      expect(reasons, hasLength(1));
      expect(reasons.first, contains('401'));
    });

    test('isSessionRevocationError identifies PostgrestException and revocation strings', () {
      expect(
        isSessionRevocationError(
          const PostgrestException(
            message: '401: Unauthorized - Session has been revoked or school subscription is inactive.',
            code: 'P0001',
          ),
        ),
        isTrue,
      );
      expect(
        isSessionRevocationError(
          const PostgrestException(message: 'Unauthorized', code: 'PT401'),
        ),
        isTrue,
      );
      expect(
        isSessionRevocationError(Exception('SocketException: Connection timed out')),
        isFalse,
      );
    });
  });

  group('DocumentModel audience visibility (school, class, group, multi-student, individual)', () {
    Map<String, dynamic> buildRow({
      String? classId,
      String? description,
    }) {
      return {
        'id': 'doc-1',
        'school_id': 'school-1',
        'class_id': classId,
        'title': 'Circulaire',
        'description': description,
        'category': 'administrative',
        'file_url': 'https://example.com/file.pdf',
        'file_name': 'file.pdf',
        'created_at': '2026-09-15T10:00:00.000Z',
      };
    }

    test('School-wide document is visible to every student in the school', () {
      final doc = DocumentModel.fromJson(
        buildRow(description: 'Note générale\n[Semestre: 1] [Type: administrative]'),
      );

      expect(doc.cleanDescription, 'Note générale');
      expect(doc.isVisibleToStudent(userId: 'stu-1', classId: 'cls-1', groupId: 'grp-1'), isTrue);
      expect(doc.isVisibleToStudent(userId: 'stu-2', classId: 'cls-2'), isTrue);
    });

    test('Class document is visible only to students in that class', () {
      final doc = DocumentModel.fromJson(
        buildRow(classId: 'cls-1', description: '[Semestre: 1] [Type: courses]'),
      );

      expect(doc.isVisibleToStudent(userId: 'stu-1', classId: 'cls-1', groupId: 'grp-1'), isTrue);
      expect(doc.isVisibleToStudent(userId: 'stu-2', classId: 'cls-2', groupId: 'grp-2'), isFalse);
    });

    test('Academic class-group document is visible only to students in that group', () {
      final doc = DocumentModel.fromJson(
        buildRow(
          classId: 'cls-1',
          description: 'TP Info\n[Semestre: 1] [Type: courses] [Group: grp-1|Groupe A|3ème Info]',
        ),
      );

      expect(doc.groupId, 'grp-1');
      expect(doc.groupName, 'Groupe A');
      expect(doc.groupClassName, '3ème Info');
      expect(doc.cleanDescription, 'TP Info');
      expect(doc.isVisibleToStudent(userId: 'stu-1', classId: 'cls-1', groupId: 'grp-1'), isTrue);
      // Same class, different group -> hidden!
      expect(doc.isVisibleToStudent(userId: 'stu-2', classId: 'cls-1', groupId: 'grp-2'), isFalse);
      expect(doc.isVisibleToStudent(userId: 'stu-3', classId: 'cls-1', groupId: null), isFalse);
    });

    test('Multi-student group document is visible only to selected students', () {
      final doc = DocumentModel.fromJson(
        buildRow(
          description:
              'Convocation sortie\n[Semestre: 2] [Type: administrative] [Students: stu-1|Ahmed Ben Ali|MAT01;;stu-3|Sarra Tounsi|MAT03]',
        ),
      );

      expect(doc.targetStudents, hasLength(2));
      expect(doc.cleanDescription, 'Convocation sortie');
      expect(doc.isVisibleToStudent(userId: 'stu-1', classId: 'cls-1'), isTrue);
      expect(doc.isVisibleToStudent(userId: 'stu-3', classId: 'cls-2'), isTrue);
      expect(doc.isVisibleToStudent(userId: 'stu-2', classId: 'cls-1'), isFalse);
    });

    test('Individual student document is visible only to that student', () {
      final doc = DocumentModel.fromJson(
        buildRow(
          description: '[Semestre: 1] [Type: attestation] [Student: stu-9|Youssef|MAT09]',
        ),
      );

      expect(doc.studentId, 'stu-9');
      expect(doc.isVisibleToStudent(userId: 'stu-9', classId: 'cls-1'), isTrue);
      expect(doc.isVisibleToStudent(userId: 'stu-1', classId: 'cls-1'), isFalse);
    });
  });
}
