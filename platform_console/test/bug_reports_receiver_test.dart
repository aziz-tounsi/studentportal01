import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:platform_console/presentation/providers/console_auth_provider.dart';
import 'package:platform_console/presentation/providers/platform_provider.dart';
import 'package:platform_console/presentation/screens/console_dashboard_screen.dart';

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
}

void main() {
  testWidgets(
      'ConsoleDashboardScreen bug reports view displays admin reports with contact metadata and multiple attachments',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          consoleAuthProvider.overrideWith(_AuthedConsoleAuthNotifier.new),
          platformProvider.overrideWith(_SeededBugReportsPlatformNotifier.new),
        ],
        child: const MaterialApp(
          home: ConsoleDashboardScreen(currentRoute: '/bugs'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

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
}
