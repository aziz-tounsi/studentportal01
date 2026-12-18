import 'package:admin_dashboard/data/models/user_model.dart';
import 'package:admin_dashboard/data/services/school_branding_service.dart';
import 'package:admin_dashboard/presentation/providers/auth_provider.dart';
import 'package:admin_dashboard/presentation/providers/password_reset_badge_provider.dart';
import 'package:admin_dashboard/presentation/widgets/admin_sidebar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _FakeLogoutAuthNotifier extends AuthNotifier {
  bool signOutCalled = false;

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
          isActive: true,
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
      );

  @override
  Future<void> signOut({
    bool global = false,
    Future<void> Function()? onFlushPendingWork,
  }) async {
    signOutCalled = true;
    state = AdminAuthState(accessVerified: true);
  }
}

void main() {
  testWidgets(
      'AdminSidebar Déconnexion opens blurred confirmation dialog matching delete modal and signs out only when confirmed',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final notifier = _FakeLogoutAuthNotifier();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(() => notifier),
          pendingPasswordResetCountProvider.overrideWith((_) async => 0),
          currentSchoolBrandingProvider.overrideWith((_) async => {
                'id': 'school-1',
                'name': 'Lycée Talim',
              }),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            final authRefresh = ValueNotifier<int>(0);
            ref.listen<AdminAuthState>(authProvider, (prev, next) {
              if (prev?.isAuthenticated != next.isAuthenticated) {
                authRefresh.value++;
              }
            });
            final router = GoRouter(
              initialLocation: '/dashboard',
              refreshListenable: authRefresh,
              redirect: (_, state) {
                final s = ref.read(authProvider);
                final onLogin = state.matchedLocation == '/login';
                if (!s.isAuthenticated) return onLogin ? null : '/login';
                if (onLogin) return '/';
                return null;
              },
              routes: [
                GoRoute(
                  path: '/login',
                  builder: (_, _) => const Scaffold(
                    body: Center(child: Text('LOGIN_SCREEN_ACTIVE')),
                  ),
                ),
                GoRoute(
                  path: '/dashboard',
                  builder: (_, _) => const Scaffold(
                    body: Row(
                      children: [
                        AdminSidebar(currentRoute: '/dashboard'),
                        Expanded(child: Center(child: Text('DASHBOARD_ACTIVE'))),
                      ],
                    ),
                  ),
                ),
                GoRoute(
                  path: '/',
                  builder: (_, _) => const Scaffold(
                    body: Row(
                      children: [
                        AdminSidebar(currentRoute: '/dashboard'),
                        Expanded(child: Center(child: Text('DASHBOARD_ACTIVE'))),
                      ],
                    ),
                  ),
                ),
              ],
            );
            return MaterialApp.router(routerConfig: router);
          },
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(find.text('DASHBOARD_ACTIVE'), findsOneWidget);
    expect(find.text('Déconnexion'), findsOneWidget);

    // 1. Clicking sidebar Déconnexion opens blurred confirmation dialog without signing out.
    await tester.tap(find.text('Déconnexion'));
    await tester.pumpAndSettle();

    expect(
      find.ancestor(
        of: find.byType(AlertDialog),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Confirmer la déconnexion ?'), findsOneWidget);
    expect(find.text('Annuler'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Déconnexion'),
      ),
      findsOneWidget,
    );
    expect(notifier.signOutCalled, isFalse);
    expect(notifier.state.isAuthenticated, isTrue);

    // 2. Clicking Annuler dismisses without signing out.
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(notifier.signOutCalled, isFalse);
    expect(notifier.state.isAuthenticated, isTrue);
    expect(find.text('DASHBOARD_ACTIVE'), findsOneWidget);

    // 3. Clicking outside the dialog barrier also dismisses without signing out.
    await tester.tap(find.text('Déconnexion'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(notifier.signOutCalled, isFalse);
    expect(notifier.state.isAuthenticated, isTrue);

    // 4. Reopening and clicking confirm Déconnexion signs out and routes to /login.
    await tester.tap(find.text('Déconnexion'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Déconnexion'),
      ),
    );
    await tester.pumpAndSettle();

    expect(notifier.signOutCalled, isTrue);
    expect(notifier.state.isAuthenticated, isFalse);
    expect(find.text('LOGIN_SCREEN_ACTIVE'), findsOneWidget);
    expect(find.text('DASHBOARD_ACTIVE'), findsNothing);
  });
}
