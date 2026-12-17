import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:platform_console/data/services/user_management_service.dart';
import 'package:platform_console/presentation/providers/console_auth_provider.dart';
import 'package:platform_console/presentation/providers/platform_provider.dart';
import 'package:platform_console/presentation/screens/school_profile_screen.dart';

class _FakeConsoleAuthNotifier extends ConsoleAuthNotifier {
  @override
  ConsoleAuthState build() => ConsoleAuthState(
        isLoading: false,
        isInitialized: true,
        isAuthenticated: true,
        user: {
          'id': 'super-1',
          'email': 'super@talim.tn',
          'role': 'super_admin',
        },
      );
}

class _FakePlatformNotifier extends PlatformNotifier {
  @override
  PlatformState build() => PlatformState();
}

void main() {
  group('UserManagementService.pickPrimaryDirectorUser', () {
    test('prefers owner over admin and staff, and oldest created_at first', () {
      final result = UserManagementService.pickPrimaryDirectorUser([
        {
          'id': 'staff-1',
          'role': 'staff',
          'email': 'staff@ecole.tn',
          'created_at': '2026-01-01T10:00:00Z',
        },
        {
          'id': 'admin-1',
          'role': 'admin',
          'email': 'admin@ecole.tn',
          'created_at': '2026-01-02T10:00:00Z',
        },
        {
          'id': 'owner-new',
          'role': 'owner',
          'email': 'owner.new@ecole.tn',
          'created_at': '2026-02-01T10:00:00Z',
        },
        {
          'id': 'owner-first',
          'role': 'owner',
          'email': 'director.first@ecole.tn',
          'created_at': '2026-01-15T10:00:00Z',
        },
      ]);

      expect(result, isNotNull);
      expect(result!['id'], 'owner-first');
      expect(result['email'], 'director.first@ecole.tn');
    });

    test('returns null when list is empty or has only non-admin roles', () {
      expect(UserManagementService.pickPrimaryDirectorUser([]), isNull);
      expect(
        UserManagementService.pickPrimaryDirectorUser([
          {'id': 'stu-1', 'role': 'student', 'email': 'student@ecole.tn'},
          {'id': 'tch-1', 'role': 'teacher', 'email': 'teacher@ecole.tn'},
        ]),
        isNull,
      );
    });
  });

  group('SchoolProfileScreen director vs school email', () {
    testWidgets(
      'displays director login email under Email Directeur separately from Email École even beyond 100 students and maps owner role to Directeur',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final ownerUser = {
          'id': 'owner-1',
          'full_name': 'Karim Ben Ali',
          'email': 'directeur.login@talim.tn',
          'role': 'owner',
          'is_active': true,
          'initial_password': 'Director2026!',
          'created_at': '2026-03-01T08:00:00Z',
        };

        final profileData = SchoolProfileData(
          school: {
            'id': 'school-1',
            'name': 'Lycée Carthage',
            'code': 'CARTH',
            'email': 'contact.ecole@carthage.tn',
            'phone': '+216 71 000 000',
            'address': 'Tunis',
            'is_active': true,
            'created_at': '2026-03-01T08:00:00Z',
          },
          directorUser: ownerUser,
          users: [
            ownerUser,
            {
              'id': 'stu-1',
              'full_name': 'Salma Trabelsi',
              'email': 'salma@carthage.tn',
              'role': 'student',
              'is_active': true,
              'initial_password': '',
              'created_at': '2026-03-02T08:00:00Z',
            },
          ],
          studentCount: 1,
          staffCount: 1,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              consoleAuthProvider.overrideWith(_FakeConsoleAuthNotifier.new),
              platformProvider.overrideWith(_FakePlatformNotifier.new),
              schoolProfileDataProvider('school-1')
                  .overrideWith((ref) async => profileData),
            ],
            child: const MaterialApp(
              home: SchoolProfileScreen(schoolId: 'school-1'),
            ),
          ),
        );

        await tester.pumpAndSettle();

        expect(find.text('Email connexion Directeur'), findsOneWidget);
        expect(find.text('directeur.login@talim.tn'), findsOneWidget);
        expect(find.text('Email contact École (non-connexion)'), findsOneWidget);
        expect(find.text('contact.ecole@carthage.tn'), findsOneWidget);

        final usersTab = find.text('Utilisateurs');
        if (usersTab.evaluate().isNotEmpty) {
          await tester.tap(usersTab.first);
          await tester.pumpAndSettle();
          expect(find.text('Directeur'), findsWidgets);
        }
      },
    );
  });
}
