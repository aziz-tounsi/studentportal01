import 'package:admin_dashboard/data/models/user_model.dart';
import 'package:admin_dashboard/data/services/school_branding_service.dart';
import 'package:admin_dashboard/presentation/providers/auth_provider.dart';
import 'package:admin_dashboard/presentation/providers/password_reset_badge_provider.dart';
import 'package:admin_dashboard/presentation/providers/users_provider.dart';
import 'package:admin_dashboard/presentation/screens/users/users_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

class _FakeAuth extends AuthNotifier {
  @override
  AdminAuthState build() => AdminAuthState(
        isAuthenticated: true,
        accessVerified: true,
        user: UserModel(
          id: 'admin-1',
          schoolId: 'school-1',
          email: 'admin@ecole.tn',
          fullName: 'Admin',
          role: 'admin',
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
      );
}

class _FakeUsers extends UsersNotifier {
  final UsersState _initial;
  _FakeUsers(this._initial);
  @override
  Future<UsersState> build() async => _initial;
}

void main() {
  testWidgets('UsersScreen paginate 1->2->3->2 cleanly', (tester) async {
    await initializeDateFormatting('fr_FR');
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final users = List.generate(
      140,
      (i) => UserModel(
        id: 'stu-$i',
        schoolId: 'school-1',
        email: 'stu$i@ecole.tn',
        fullName: 'Student $i',
        role: 'student',
        gender: i % 2 == 0 ? 'M' : 'F',
        dateOfBirth: DateTime(2016, 1, 1),
        nationality: 'Tunisienne',
        niveauCode: '4P',
        className: '4eme-Lynne',
        studentCode: 'STU-$i',
        createdAt: DateTime(2026, 9, 1),
        updatedAt: DateTime(2026, 9, 1),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(() => _FakeAuth()),
          usersProvider.overrideWith(() => _FakeUsers(UsersState(users: users))),
          pendingPasswordResetCountProvider.overrideWith((_) async => 0),
          currentSchoolBrandingProvider.overrideWith(
            (_) async => {'id': 'school-1', 'name': 'Test School'},
          ),
        ],
        child: const MaterialApp(home: UsersScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Page 1 sur 7'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    expect(find.text('Page 2 sur 7'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    expect(find.text('Page 3 sur 7'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pumpAndSettle();
    expect(find.text('Page 2 sur 7'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pumpAndSettle();
    expect(find.text('Page 1 sur 7'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
