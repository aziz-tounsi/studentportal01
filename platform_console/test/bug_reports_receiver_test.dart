import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:platform_console/presentation/providers/console_auth_provider.dart';
import 'package:platform_console/presentation/providers/platform_provider.dart';
import 'package:platform_console/presentation/screens/console_dashboard_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _AuthedConsoleAuthNotifier extends ConsoleAuthNotifier {
  @override
  ConsoleAuthState build() => ConsoleAuthState(
        isInitialized: true,
        isLoading: false,
        isAuthenticated: true,
        user: {
          'id': 'sa-1',
          'email': 'superadmin@talim.tn',
          'full_name': 'Super Admin',
          'role': 'super_admin',
        },
      );
}

class _SeededBugReportsPlatformNotifier extends PlatformNotifier {
  int refreshCalls = 0;

  @override
  PlatformState build() => PlatformState(
        isLoading: false,
        bugReports: [
          {
            'id': 'bug-admin-1',
            'user_id': 'admin-1',
            'school_id': 'school-1',
            'school_name': 'Lycée Talim Kairouan',
            'student_name': 'Directeur Talim',
            'student_code': 'ADMIN • ADMIN',
            'reporter_phone': '+216 20 111 222',
            'reporter_email': 'dir@talim.tn',
            'reporter_role': 'admin',
            'reporter_source': 'admin_dashboard',
            'title': 'Export PDF notes bloqué',
            'description': 'Le téléchargement reste bloqué quand la classe dépasse 35 élèves.',
            'category': 'functional',
            'attachment_urls': [
              'https://example.com/storage/v1/object/public/suggestions/bug_reports/screen.png',
              'https://example.com/storage/v1/object/public/documents/bug_reports/crash_trace.log',
            ],
            'device_info': {
              'source': 'admin_dashboard',
              'role': 'admin',
              'attachment_names': ['capture_ecran.png', 'crash_trace.log'],
            },
            'status': 'open',
            'created_at': '2026-12-16T11:30:00Z',
          },
        ],
      );

  @override
  Future<void> refreshBugReports() async {
    refreshCalls++;
  }
}

class _MockedClientPlatformNotifier extends PlatformNotifier {
  _MockedClientPlatformNotifier(SupabaseClient client) {
    testSupabaseClient = client;
  }

  @override
  PlatformState build() => PlatformState(
        isLoading: false,
        schools: [
          {'id': 'school-1', 'name': 'Fajr AlBayan'},
        ],
      );
}

void main() {
  testWidgets(
      'ConsoleDashboardScreen bug reports view displays admin reports, attachments, and Actualiser button',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final notifier = _SeededBugReportsPlatformNotifier();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          consoleAuthProvider.overrideWith(_AuthedConsoleAuthNotifier.new),
          platformProvider.overrideWith(() => notifier),
        ],
        child: const MaterialApp(
          home: ConsoleDashboardScreen(currentRoute: '/bugs'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Refresh button triggers refreshBugReports
    final refreshIcon = find.byIcon(Icons.refresh_rounded);
    expect(refreshIcon, findsOneWidget);
    await tester.tap(refreshIcon);
    await tester.pump();
    expect(notifier.refreshCalls, 1);

    // Table renders school, admin reporter badge, contact phone, title, and attachment counter
    expect(find.text('Lycée Talim Kairouan'), findsOneWidget);
    expect(find.text('Directeur Talim'), findsOneWidget);
    expect(find.text('ADMIN'), findsOneWidget);
    expect(find.text('+216 20 111 222'), findsOneWidget);
    expect(find.text('Export PDF notes bloqué'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);

    // Open details modal and verify full contact details + both attachments appear
    await tester.ensureVisible(find.text('Détails'));
    await tester.tap(find.text('Détails'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('dir@talim.tn'), findsOneWidget);
    expect(find.text('PIÈCES JOINTES (2)'), findsOneWidget);
    expect(find.text('crash_trace.log'), findsOneWidget);
    expect(find.text('Cliquer pour ouvrir / télécharger'), findsOneWidget);
  });

  test('PlatformNotifier recovers admin bug reports from suggestions fallback when bug_reports returns 404 PGRST205',
      () async {
    String? updatedSuggestionBody;

    final mockClient = MockClient((request) async {
      final path = request.url.path;

      if (path.endsWith('/rest/v1/bug_reports')) {
        return http.Response(
          jsonEncode({
            'code': 'PGRST205',
            'message': "Could not find the table 'public.bug_reports' in the schema cache",
          }),
          404,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.endsWith('/rest/v1/suggestions')) {
        if (request.method == 'PATCH') {
          updatedSuggestionBody = request.body;
          return http.Response(
            jsonEncode([]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode([
            {
              'id': 'sugg-bug-1',
              'student_id': 'admin-1',
              'school_id': 'school-1',
              'subject': 'Bug création élève',
              'title': 'Bug création élève',
              'message': '[BUG REPORT ADMIN - Bug fonctionnel]\nErreur lors de la sauvegarde',
              'body': '[BUG REPORT ADMIN - Bug fonctionnel]\nErreur lors de la sauvegarde',
              'suggestion_type': 'bug_report',
              'status': 'sent',
              'has_attachment': true,
              'attachment_url': 'https://cdn.talim.tn/bug1.png',
              'student_name': 'Directeur Fajr',
              'student_code': 'ADMIN • OWNER',
              'created_at': '2026-12-17T08:45:00Z',
            },
          ]),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.endsWith('/rest/v1/suggestion_attachments')) {
        return http.Response(
          jsonEncode([
            {
              'suggestion_id': 'sugg-bug-1',
              'file_url': 'https://cdn.talim.tn/bug2.log',
            },
          ]),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.endsWith('/rest/v1/users')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'admin-1',
              'full_name': 'Directeur Fajr',
              'phone': '+216 55 123 456',
              'email': 'fajrelbayen@gmail.com',
              'student_code': null,
              'role': 'owner',
              'school_id': 'school-1',
              'schools': {'name': 'Fajr AlBayan'},
            },
          ]),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }

      return http.Response(
        '[]',
        200,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    });

    final supabase = SupabaseClient(
      'https://test.supabase.co',
      'test-anon-key',
      httpClient: mockClient,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

    final container = ProviderContainer(
      overrides: [
        platformProvider.overrideWith(() => _MockedClientPlatformNotifier(supabase)),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(platformProvider.notifier);
    await notifier.refreshBugReports();

    final bugs = container.read(platformProvider).bugReports;
    expect(bugs, hasLength(1));
    final bug = bugs.first;
    expect(bug['id'], 'sugg-bug-1');
    expect(bug['school_name'], 'Fajr AlBayan');
    expect(bug['reporter_source'], 'admin_dashboard');
    expect(bug['reporter_role'], 'owner');
    expect(bug['reporter_phone'], '+216 55 123 456');
    expect(bug['reporter_email'], 'fajrelbayen@gmail.com');
    expect(bug['category'], 'functional');
    expect(bug['status'], 'open');
    expect(
      bug['attachment_urls'],
      ['https://cdn.talim.tn/bug1.png', 'https://cdn.talim.tn/bug2.log'],
    );

    // Resolving a suggestions fallback ticket maps status to 'replied' enum in DB
    await notifier.updateBugReportStatus('sugg-bug-1', 'resolved', isFallback: true);
    expect(updatedSuggestionBody, isNotNull);
    expect(jsonDecode(updatedSuggestionBody!)['status'], 'replied');
    expect(container.read(platformProvider).bugReports.first['status'], 'resolved');
  });
}
