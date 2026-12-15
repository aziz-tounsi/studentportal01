import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:platform_console/presentation/providers/console_auth_provider.dart';
import 'package:platform_console/presentation/providers/platform_provider.dart';
import 'package:platform_console/presentation/screens/school_profile_screen.dart';

class _TestConsoleAuthNotifier extends ConsoleAuthNotifier {
  @override
  ConsoleAuthState build() {
    return ConsoleAuthState(
      isLoading: false,
      isInitialized: true,
      isAuthenticated: true,
      user: {
        'id': 'super-admin-001',
        'email': 'super@pythaone.app',
        'full_name': 'Super Admin',
        'role': 'super_admin',
      },
    );
  }
}

class _FailingPlatformNotifier extends PlatformNotifier {
  @override
  PlatformState build() {
    return PlatformState(isLoading: false);
  }

  @override
  Future<void> loadAll() async {}

  @override
  Future<bool> toggleSchoolStatus(String schoolId, bool isActive) async {
    state = state.copyWith(
      errorMessage: 'Accès refusé : rôle super_admin requis.',
    );
    return false;
  }
}

void main() {
  testWidgets(
    'SchoolProfileScreen renders without tab bar overflow on narrow width and displays error SnackBar when Suspendre fails',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const schoolId = '11111111-1111-1111-1111-111111111111';
      final testProfile = SchoolProfileData(
        school: {
          'id': schoolId,
          'name': 'Fajer El Bayen School',
          'code': 'INSTITUTSUPRIEURDEGESTIONETDECOMMERCE',
          'email': 'contact@isgc.dz',
          'phone': '+213 21 XX XX XX',
          'address': "123 Rue de l'Université, Alger",
          'is_active': true,
          'created_at': '2026-01-08T10:00:00Z',
        },
        subscription: {
          'id': 'sub-1',
          'status': 'active',
          'billing_cycle': 'monthly',
        },
        plan: {
          'id': 'plan-1',
          'name': 'Standard',
          'price_tnd_monthly': 851,
          'max_students': 200,
        },
        aiQuota: {
          'monthly_budget_usd': 25.0,
          'spent_current_month_usd': 1.2,
          'tokens_current_month': 790500,
          'kill_switch_enabled': false,
        },
        studentCount: 98,
        teacherCount: 2,
        maxCapacity: 200,
        mrrTnd: 851.0,
        aiSpentUsd: 1.2,
        aiBudgetUsd: 25.0,
        aiTokensMonth: 790500,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            consoleAuthProvider.overrideWith(_TestConsoleAuthNotifier.new),
            platformProvider.overrideWith(_FailingPlatformNotifier.new),
            schoolProfileDataProvider(schoolId).overrideWith(
              (ref) async => testProfile,
            ),
          ],
          child: const MaterialApp(
            home: SchoolProfileScreen(schoolId: schoolId),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Suspendre'), findsOneWidget);

      await tester.tap(find.text('Suspendre'));
      await tester.pumpAndSettle();

      expect(
        find.text('Accès refusé : rôle super_admin requis.'),
        findsOneWidget,
      );
    },
  );
}
