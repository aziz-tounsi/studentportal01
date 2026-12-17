import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:platform_console/core/localization/console_translations.dart';
import 'package:platform_console/presentation/widgets/console_admin_sessions_panel.dart';
import 'package:platform_console/presentation/widgets/console_school_team_panel.dart';

void main() {
  testWidgets(
    'ConsoleAdminSessionsPanel groups live devices and history per school with exact desktop names and Admins & Staff button',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime.now().toUtc();
      final schools = [
        {'id': 'sch-1', 'name': 'École Al Bayan', 'code': 'ALB', 'is_active': true},
        {'id': 'sch-2', 'name': 'Lycée Carthage', 'code': 'CRT', 'is_active': true},
      ];
      final sessions = [
        {
          'id': 'sess-1',
          'school_id': 'sch-1',
          'school_name': 'École Al Bayan',
          'school_code': 'ALB',
          'user_id': 'u-1',
          'user_full_name': 'Amira Directrice',
          'user_email': 'dir@albayan.tn',
          'user_role': 'owner',
          'desktop_name': 'PC-DIRECTION-01',
          'windows_user': 'amira',
          'app_mode': 'desktop_app',
          'os_name': 'Windows 11 (x64)',
          'browser_name': 'Talim Desktop',
          'ip_address': '197.1.2.3',
          'status': 'active',
          'is_revoked': false,
          'logged_in_at': now.subtract(const Duration(minutes: 25)).toIso8601String(),
          'last_seen_at': now.toIso8601String(),
        },
        {
          'id': 'sess-2',
          'school_id': 'sch-2',
          'school_name': 'Lycée Carthage',
          'school_code': 'CRT',
          'user_id': 'u-2',
          'user_full_name': 'Sami Surveillant',
          'user_email': 'sami@carthage.tn',
          'user_role': 'staff',
          'desktop_name': 'POSTE-SURVEILLANCE-B',
          'app_mode': 'desktop_app',
          'os_name': 'Windows 10 (x64)',
          'status': 'idle',
          'is_revoked': false,
          'logged_in_at': now.subtract(const Duration(hours: 2)).toIso8601String(),
          'last_seen_at': now.toIso8601String(),
          'inactive_at': now.subtract(const Duration(minutes: 8)).toIso8601String(),
        },
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ConsoleAdminSessionsPanel(
                schools: schools,
                language: ConsoleLanguage.fr,
                initialSessions: sessions,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('École Al Bayan'), findsOneWidget);
      expect(find.text('Lycée Carthage'), findsOneWidget);
      expect(find.text('PC-DIRECTION-01'), findsOneWidget);
      expect(find.text('POSTE-SURVEILLANCE-B'), findsOneWidget);
      expect(find.textContaining('Inactif dès :'), findsOneWidget);
      expect(find.text('Déconnecter'), findsNWidgets(2));
      expect(find.text('Admins & Staff'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ConsoleSchoolTeamPanel manages both school admins and staff with kick, role switching, and filters',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final school = {'id': 'sch-1', 'name': 'École Al Bayan', 'code': 'ALB'};
      final members = [
        {
          'id': 'u-owner',
          'full_name': 'Amira Directrice',
          'email': 'dir@albayan.tn',
          'role': 'owner',
          'is_active': true,
          'initial_password': 'DirPassword1!',
        },
        {
          'id': 'u-admin',
          'full_name': 'Karim Admin',
          'email': 'karim@albayan.tn',
          'role': 'admin',
          'is_active': true,
          'initial_password': 'AdmPassword2!',
        },
        {
          'id': 'u-staff',
          'full_name': 'Sonia Staff',
          'email': 'sonia@albayan.tn',
          'role': 'staff',
          'is_active': true,
          'initial_password': 'StfPassword3!',
        },
      ];
      final activeSessions = [
        {
          'id': 'sess-owner',
          'user_id': 'u-owner',
          'status': 'active',
          'is_revoked': false,
        },
        {
          'id': 'sess-staff',
          'user_id': 'u-staff',
          'status': 'active',
          'is_revoked': false,
        },
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ConsoleSchoolTeamPanel(
                school: school,
                initialMembers: members,
                initialSessions: activeSessions,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Amira Directrice'), findsOneWidget);
      expect(find.text('Karim Admin'), findsOneWidget);
      expect(find.text('Sonia Staff'), findsOneWidget);
      expect(find.text('Ajouter Admin / Staff'), findsOneWidget);
      // Both the connected owner and connected staff can be kicked from SaaS Console
      expect(find.text('Déconnecter'), findsNWidgets(2));
      expect(find.text('Administrateurs (2)'), findsOneWidget);
      expect(find.text('Staff (1)'), findsOneWidget);

      // Filter by Staff only
      await tester.tap(find.text('Staff (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Sonia Staff'), findsOneWidget);
      expect(find.text('Karim Admin'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
