import 'package:admin_dashboard/data/models/dashboard_models.dart';
import 'package:admin_dashboard/data/models/user_model.dart';
import 'package:admin_dashboard/data/services/school_branding_service.dart';
import 'package:admin_dashboard/presentation/providers/auth_provider.dart';
import 'package:admin_dashboard/presentation/providers/dashboard_provider.dart';
import 'package:admin_dashboard/presentation/providers/password_reset_badge_provider.dart';
import 'package:admin_dashboard/presentation/screens/dashboard/dashboard_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

class _TestAuthNotifier extends AuthNotifier {
  final AdminAuthState _initial;
  _TestAuthNotifier(this._initial);

  @override
  AdminAuthState build() => _initial;

  void switchSchool({
    required String userId,
    required String schoolId,
    required String email,
  }) {
    state = AdminAuthState(
      isLoading: false,
      isAuthenticated: true,
      accessVerified: true,
      user: UserModel(
        id: userId,
        schoolId: schoolId,
        email: email,
        fullName: 'Directeur $schoolId',
        role: 'admin',
        isActive: true,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      ),
    );
  }

  @override
  Future<void> signOut({
    bool global = false,
    Future<void> Function()? onFlushPendingWork,
  }) async {
    state = AdminAuthState(isAuthenticated: false, accessVerified: true);
  }
}

class _TestDashboardNotifier extends DashboardNotifier {
  final Map<String, DashboardState Function()> _loaders;
  final List<String> loadedSchoolIds = [];

  _TestDashboardNotifier(this._loaders);

  @override
  bool get enableRealtime => false;

  @override
  Future<DashboardState> loadDashboardForSchool(String schoolId) async {
    loadedSchoolIds.add(schoolId);
    final fn = _loaders[schoolId];
    if (fn != null) return fn();
    return DashboardState(
      kpis: DashboardKpis(),
      lastUpdated: DateTime.now(),
    );
  }
}

void main() {
  test(
    'DashboardNotifier resets stale school data immediately when signing out or switching to a fresh school and silentRefresh updates in place',
    () async {
      final authNotifier = _TestAuthNotifier(
        AdminAuthState(
          isLoading: false,
          isAuthenticated: true,
          accessVerified: true,
          user: UserModel(
            id: 'user-a',
            schoolId: 'school-a',
            email: 'admin@schoola.tn',
            fullName: 'Admin A',
            role: 'admin',
            isActive: true,
            createdAt: DateTime(2026, 1, 1),
            updatedAt: DateTime(2026, 1, 1),
          ),
        ),
      );

      int schoolBStudents = 0;

      final dashboardNotifier = _TestDashboardNotifier({
        'school-a': () => DashboardState(
              kpis: DashboardKpis(
                totalStudents: 42,
                totalTeachers: 8,
                totalClasses: 4,
                totalPaymentsCollected: 12500,
              ),
              lastUpdated: DateTime(2026, 12, 17, 9, 0),
            ),
        'school-b': () => DashboardState(
              kpis: DashboardKpis(
                totalStudents: schoolBStudents,
                totalTeachers: 0,
                totalClasses: 0,
                totalPaymentsCollected: 0,
              ),
              lastUpdated: DateTime.now(),
            ),
      });

      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(() => authNotifier),
          dashboardProvider.overrideWith(() => dashboardNotifier),
        ],
      );
      addTearDown(container.dispose);

      // 1. Initial load reflects School A
      final initialState = await container.read(dashboardProvider.future);
      expect(initialState.kpis.totalStudents, 42);
      expect(initialState.kpis.totalClasses, 4);
      expect(dashboardNotifier.loadedSchoolIds, ['school-a']);

      // 2. Sign out clears stats immediately without retaining School A numbers
      await authNotifier.signOut();
      final signedOutState = await container.read(dashboardProvider.future);
      expect(signedOutState.kpis.totalStudents, 0);
      expect(signedOutState.kpis.totalPaymentsCollected, 0);

      // 3. Log into fresh School B — must immediately show School B's empty data (0), never School A's 42
      authNotifier.switchSchool(
        userId: 'user-b',
        schoolId: 'school-b',
        email: 'admin@schoolb.tn',
      );
      final freshSchoolState = await container.read(dashboardProvider.future);
      expect(freshSchoolState.kpis.totalStudents, 0);
      expect(freshSchoolState.kpis.totalClasses, 0);
      expect(dashboardNotifier.loadedSchoolIds, ['school-a', 'school-b']);

      // 4. Live silentRefresh updates stats in place without clearing data to loading
      schoolBStudents = 3;
      await container.read(dashboardProvider.notifier).silentRefresh();
      final updatedAsync = container.read(dashboardProvider);
      expect(updatedAsync.isLoading, isFalse);
      expect(updatedAsync.requireValue.kpis.totalStudents, 3);
    },
  );

  group('Dashboard Répartition par Niveaux vs Niveaux et Filières', () {
    test(
      'computeSchoolClassDistribution groups by niveau only when school has no filières',
      () {
        final result = computeSchoolClassDistribution(
          [
            {
              'id': 'c1',
              'section_id': null,
              'sections': null,
              'niveaux': {
                'id': 'n6',
                'name': '6ème Année Primaire',
                'code': '6P',
                'cycle': 'primaire',
                'display_order': 6,
              },
            },
            {
              'id': 'c2',
              'section_id': null,
              'sections': null,
              'niveaux': {
                'id': 'n1',
                'name': '1ère Année Primaire',
                'code': '1P',
                'cycle': 'primaire',
                'display_order': 1,
              },
            },
          ],
          {'c1': 25, 'c2': 25},
        );

        expect(result.hasFilieres, isFalse);
        expect(result.filieres, isEmpty);
        expect(result.niveauDistribution.map((e) => e.label).toList(), [
          '1ère Primaire',
          '6ème Primaire',
        ]);
        expect(result.niveauDistribution.first.count, 25);
        expect(result.niveauDistribution.first.percentage, 50);
      },
    );

    test(
      'computeSchoolClassDistribution exposes both niveau and filière breakdowns when filières exist',
      () {
        final result = computeSchoolClassDistribution(
          [
            {
              'id': 'c-1s',
              'section_id': null,
              'sections': null,
              'niveaux': {
                'id': 'n1s',
                'name': '1ère Année Secondaire',
                'code': '1S',
                'cycle': 'secondaire',
                'display_order': 10,
              },
            },
            {
              'id': 'c-2s-math',
              'section_id': 'sec-m',
              'sections': {'id': 'sec-m', 'name': 'Mathématiques'},
              'niveaux': {
                'id': 'n2s',
                'name': '2ème Année Secondaire',
                'code': '2S',
                'cycle': 'secondaire',
                'display_order': 11,
              },
            },
            {
              'id': 'c-4s-sci',
              'section_id': 'sec-se',
              'sections': {'id': 'sec-se', 'name': 'Sciences Expérimentales'},
              'niveaux': {
                'id': 'n4s',
                'name': '4ème Année Secondaire',
                'code': '4S',
                'cycle': 'secondaire',
                'display_order': 13,
              },
            },
          ],
          {'c-1s': 20, 'c-2s-math': 30, 'c-4s-sci': 50},
        );

        expect(result.hasFilieres, isTrue);
        expect(result.niveauDistribution.map((e) => e.label).toList(), [
          '1ère',
          '2ème',
          'Bac',
        ]);
        expect(
          result.filieres.map((e) => e.label).toSet(),
          containsAll({'Sciences Expérimentales', 'Mathématiques', 'Tronc Commun'}),
        );
      },
    );

    testWidgets(
      'DashboardScreen displays Répartition par Niveaux when no filières exist and switches to Répartition par Niveaux et Filières with Niveaux/Filières tabs when filières exist',
      (tester) async {
        await initializeDateFormatting('fr_FR', null);
        tester.view.physicalSize = const Size(2600, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final authNotifier = _TestAuthNotifier(
          AdminAuthState(
            isLoading: false,
            isAuthenticated: true,
            accessVerified: true,
            user: UserModel(
              id: 'admin-1',
              schoolId: 'school-primaire',
              email: 'dir@primaire.tn',
              fullName: 'Directeur Primaire',
              role: 'admin',
              isActive: true,
              createdAt: DateTime(2026, 1, 1),
              updatedAt: DateTime(2026, 1, 1),
            ),
          ),
        );

        final dashboardNotifier = _TestDashboardNotifier({
          'school-primaire': () => DashboardState(
                kpis: DashboardKpis(totalStudents: 40, totalClasses: 2),
                hasFilieres: false,
                niveauDistribution: [
                  FiliereDistributionItem(
                    label: '1ère Primaire',
                    count: 20,
                    percentage: 50,
                    colorValue: 0xFF6D4CF6,
                  ),
                  FiliereDistributionItem(
                    label: '2ème Primaire',
                    count: 20,
                    percentage: 50,
                    colorValue: 0xFF10B981,
                  ),
                ],
                filieres: const [],
                lastUpdated: DateTime.now(),
              ),
          'school-lycee': () => DashboardState(
                kpis: DashboardKpis(totalStudents: 60, totalClasses: 2),
                hasFilieres: true,
                niveauDistribution: [
                  FiliereDistributionItem(
                    label: '3ème',
                    count: 25,
                    percentage: 42,
                    colorValue: 0xFF6D4CF6,
                  ),
                  FiliereDistributionItem(
                    label: 'Bac',
                    count: 35,
                    percentage: 58,
                    colorValue: 0xFF10B981,
                  ),
                ],
                filieres: [
                  FiliereDistributionItem(
                    label: 'Mathématiques',
                    count: 35,
                    percentage: 58,
                    colorValue: 0xFF6D4CF6,
                  ),
                  FiliereDistributionItem(
                    label: 'Informatique',
                    count: 25,
                    percentage: 42,
                    colorValue: 0xFF0284C7,
                  ),
                ],
                lastUpdated: DateTime.now(),
              ),
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(() => authNotifier),
              dashboardProvider.overrideWith(() => dashboardNotifier),
              pendingPasswordResetCountProvider.overrideWith((_) async => 0),
              currentSchoolBrandingProvider.overrideWith(
                (_) async => {'id': 'school-primaire', 'name': 'École Test'},
              ),
            ],
            child: const MaterialApp(home: DashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final distCard = find.byKey(const ValueKey('dashboard-distribution-card'));
        expect(distCard, findsOneWidget);

        // 1. Primaire school (no filières)
        expect(
          find.descendant(of: distCard, matching: find.text('Répartition par Niveaux')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: distCard, matching: find.text('Répartition par Niveaux et Filières')),
          findsNothing,
        );
        expect(
          find.descendant(of: distCard, matching: find.text('1ère Primaire')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: distCard, matching: find.text('Niveaux')),
          findsNothing,
        );
        expect(
          find.descendant(of: distCard, matching: find.text('Filières')),
          findsNothing,
        );

        // 2. Switch to Lycée school (has filières)
        authNotifier.switchSchool(
          userId: 'admin-2',
          schoolId: 'school-lycee',
          email: 'dir@lycee.tn',
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(of: distCard, matching: find.text('Répartition par Niveaux et Filières')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: distCard, matching: find.text('Niveaux')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: distCard, matching: find.text('Filières')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: distCard, matching: find.text('Bac')),
          findsOneWidget,
        );

        // Switch card view from Niveaux to Filières
        await tester.tap(
          find.descendant(of: distCard, matching: find.text('Filières')),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(of: distCard, matching: find.text('Mathématiques')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: distCard, matching: find.text('Informatique')),
          findsOneWidget,
        );
      },
    );
  });
}
