import 'package:admin_dashboard/data/models/user_model.dart';
import 'package:admin_dashboard/data/services/school_branding_service.dart';
import 'package:admin_dashboard/presentation/providers/auth_provider.dart';
import 'package:admin_dashboard/presentation/providers/password_reset_badge_provider.dart';
import 'package:admin_dashboard/presentation/screens/settings/report_bug_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestAdminAuthNotifier extends AuthNotifier {
  @override
  AdminAuthState build() => AdminAuthState(
        isLoading: false,
        isAuthenticated: true,
        accessVerified: true,
        user: UserModel(
          id: 'admin-1',
          schoolId: 'school-1',
          email: 'admin@talim.tn',
          fullName: 'Directeur Talim',
          role: 'admin',
          phone: '+216 20 000 111',
          isActive: true,
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
      );
}

void main() {
  testWidgets(
      'Admin ReportBugScreen renders all 4 bug types, file picker CTA, validates inputs, and displays sent reports',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_TestAdminAuthNotifier.new),
          pendingPasswordResetCountProvider.overrideWith((_) async => 0),
          currentSchoolBrandingProvider.overrideWith((_) async => {
                'id': 'school-1',
                'name': 'Lycée Talim',
              }),
          adminMyBugReportsProvider.overrideWith((_) async => [
                {
                  'id': 'br-1',
                  'title': 'Export PDF coupé',
                  'description': 'La dernière colonne est tronquée.',
                  'category': 'visual',
                  'attachment_urls': ['https://example.com/a.png'],
                  'status': 'in_progress',
                  'created_at': '2026-12-16T10:00:00Z',
                },
              ]),
        ],
        child: const MaterialApp(
          home: ReportBugScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Header & all 4 mobile-matching bug types appear cleanly
    expect(find.text('Signaler un bug'), findsOneWidget);
    expect(find.text('Bug fonctionnel'), findsOneWidget);
    expect(find.text('Bug visuel'), findsOneWidget);
    expect(find.text('Blocage / Crash'), findsOneWidget);
    expect(find.text('Autre problème'), findsOneWidget);

    // Attachment CTA appears cleanly
    expect(
      find.text('Ajouter des captures d\'écran ou fichiers'),
      findsOneWidget,
    );

    // Switch bug type cleanly
    await tester.tap(find.text('Blocage / Crash'));
    await tester.pump();

    // Form validation triggers on empty submit
    await tester.ensureVisible(
      find.text('Envoyer le signalement à la Console'),
    );
    await tester.tap(find.text('Envoyer le signalement à la Console'));
    await tester.pump();
    expect(find.text('Veuillez saisir un titre'), findsOneWidget);
    expect(find.text('Veuillez décrire le problème'), findsOneWidget);

    // Recent reports section displays ticket and status
    expect(find.text('Mes signalements envoyés'), findsOneWidget);
    expect(find.text('Export PDF coupé'), findsOneWidget);
    expect(find.text('En cours'), findsOneWidget);
  });
}
