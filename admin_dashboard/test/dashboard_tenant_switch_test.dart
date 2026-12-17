import 'package:admin_dashboard/data/models/dashboard_models.dart';
import 'package:admin_dashboard/data/models/user_model.dart';
import 'package:admin_dashboard/presentation/providers/auth_provider.dart';
import 'package:admin_dashboard/presentation/providers/dashboard_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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
  Future<void> signOut({bool global = false}) async {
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
}
