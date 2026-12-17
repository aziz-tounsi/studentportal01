import 'dart:convert';
import 'dart:typed_data';

import 'package:admin_dashboard/core/network/security_trace_http_client.dart';
import 'package:admin_dashboard/core/services/device_session_info_stub.dart';
import 'package:admin_dashboard/core/utils/csv_helper.dart';
import 'package:admin_dashboard/core/utils/niveau_helper.dart';
import 'package:admin_dashboard/core/utils/pagination_helper.dart';
import 'package:admin_dashboard/core/utils/school_niveaux_scope.dart';
import 'package:admin_dashboard/data/services/backup_service.dart';
import 'package:admin_dashboard/presentation/screens/settings/settings_screen.dart';
import 'package:admin_dashboard/presentation/screens/users/simple_bulk_import_screen.dart';
import 'package:admin_dashboard/presentation/widgets/admin_sessions_panel.dart';
import 'package:admin_dashboard/presentation/widgets/entity_bulk_import_views.dart';
import 'package:admin_dashboard/presentation/widgets/modern_animated_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Pagination helpers & AdminPaginationBar', () {
    test('handles empty list and out-of-range pages without RangeError', () {
      final empty1 = paginateItems<int>(const [], page: 5, perPage: 20);
      expect(empty1.items, isEmpty);
      expect(empty1.displayPage, 1);
      expect(empty1.totalPages, 1);
      expect(empty1.hasPrev, isFalse);
      expect(empty1.hasNext, isFalse);

      final items = List.generate(25, (i) => i);
      final clamped = paginateItems(items, page: 99, perPage: 10);
      expect(clamped.currentPage, 3);
      expect(clamped.displayPage, 3);
      expect(clamped.totalPages, 3);
      expect(clamped.items, [20, 21, 22, 23, 24]);

      final zeroClamped = paginateItems(
        items,
        page: -2,
        perPage: 10,
        zeroIndexed: true,
      );
      expect(zeroClamped.currentPage, 0);
      expect(zeroClamped.displayPage, 1);
      expect(zeroClamped.items.length, 10);

      final showAll = paginateItems(items, page: 3, perPage: -1);
      expect(showAll.totalPages, 1);
      expect(showAll.items.length, 25);
    });

    testWidgets('AdminPaginationBar triggers page navigation callbacks', (
      tester,
    ) async {
      final slice = paginateItems(List.generate(45, (i) => i), page: 2, perPage: 20);
      int? lastPage;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminPaginationBar(
              slice: slice,
              itemsPerPage: 20,
              perPageOptions: const [10, 20, 50, -1],
              onItemsPerPageChanged: (_) {},
              onPageChanged: (p) => lastPage = p,
            ),
          ),
        ),
      );

      expect(find.text('Page 2 sur 3'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.chevron_right));
      expect(lastPage, 3);
      await tester.tap(find.byIcon(Icons.chevron_left));
      expect(lastPage, 1);
    });
  });

  group('Niveau formatting & sorting (4P vs 4S/Bac)', () {
    test('separates 4ème Primaire from 4S/Bac in display & sorting', () {
      expect(formatNiveauCodeShort('4P'), '4ème Primaire');
      expect(formatNiveauCodeShort('4S'), 'Bac');
      expect(
        formatNiveauFullName('4ème année', code: '4P'),
        '4ème année primaire',
      );
      expect(
        formatNiveauFullName('4ème année', code: '4S'),
        '4ème année (Bac)',
      );
      expect(
        formatUserNiveauDisplay(niveauCode: '4P', className: '4eme-Lynne'),
        '4ème Primaire',
      );
      expect(
        formatUserNiveauDisplay(niveauCode: '4S', sectionCode: 'M'),
        'Bac Math',
      );

      final codes = ['4S', '7B', '4P', '1S', '1P', '9B', '6P'];
      codes.sort((a, b) => getNiveauSortOrder(a).compareTo(getNiveauSortOrder(b)));
      expect(codes, ['1P', '4P', '6P', '7B', '9B', '1S', '4S']);
    });
  });

  group('SchoolNiveauxScope isolation', () {
    final rawNiveaux = [
      {'id': 'n-1p', 'code': '1P', 'name': '1ère primaire', 'cycle': 'primaire', 'display_order': 1},
      {'id': 'n-4p', 'code': '4P', 'name': '4ème primaire', 'cycle': 'primaire', 'display_order': 4},
      {'id': 'n-6p', 'code': '6P', 'name': '6ème primaire', 'cycle': 'primaire', 'display_order': 6},
      {'id': 'n-7b', 'code': '7B', 'name': '7ème base', 'cycle': 'college', 'display_order': 7},
      {'id': 'n-4s', 'code': '4S', 'name': 'Bac', 'cycle': 'secondaire', 'display_order': 13},
      {'id': 'n-custom-other', 'code': 'CM2', 'name': 'CM2 Autre École', 'cycle': 'primaire', 'display_order': 99},
    ];

    test('scopes to school cycle and hides other schools custom niveaux', () {
      const signal = SchoolNiveauxSignal(
        schoolId: 'school-a',
        classNiveauIds: {'n-1p', 'n-4p'},
      );
      final scoped = SchoolNiveauxScope.filterRawNiveaux(rawNiveaux, signal);
      expect(scoped.map((e) => e['code']), ['1P', '4P', '6P']);

      final strict = SchoolNiveauxScope.filterRawNiveaux(
        rawNiveaux,
        signal,
        strictUsedOnly: true,
      );
      expect(strict.map((e) => e['code']), ['1P', '4P']);
    });

    test('persists hide/add preferences independently per school', () async {
      SharedPreferences.setMockInitialValues({});
      await SchoolNiveauxScope.hideNiveaux('school-a', ids: ['n-6p'], codes: ['6P']);
      await SchoolNiveauxScope.recordAddedNiveau('school-b', id: 'n-custom-other');

      final prefsA = await SchoolNiveauxScope.getPrefs('school-a');
      final prefsB = await SchoolNiveauxScope.getPrefs('school-b');
      expect(prefsA.hiddenIds, contains('n-6p'));
      expect(prefsB.hiddenIds, isEmpty);
      expect(prefsB.addedIds, contains('n-custom-other'));
    });
  });

  group('CSV helper & bulk import parsers', () {
    test('CsvHelper decodes UTF-8 BOM, Latin-1, semicolons, commas, and multiline quotes', () {
      final bytes = CsvHelper.encodeCsvWithBom([
        ['Nom complet *', 'Matières'],
        ['Amira Ben Salah', 'Mathématiques, "Logique"\nAlgorithmique'],
      ]);
      expect(bytes.take(3).toList(), [0xEF, 0xBB, 0xBF]);
      final decoded = CsvHelper.parseCsvBytes(bytes);
      expect(decoded.length, 2);
      expect(decoded[1][0], 'Amira Ben Salah');
      expect(decoded[1][1], 'Mathématiques, "Logique"\nAlgorithmique');

      final latin1Bytes = Uint8List.fromList(latin1.encode('Nom,Matière\nHélène,Français'));
      final latinRows = CsvHelper.parseCsvBytes(latin1Bytes);
      expect(latinRows[1], ['Hélène', 'Français']);
    });

    test('parseUsersImportRows allows blank student email and rejects blank non-student email', () {
      final warnings = <String>[];
      final parsed = parseUsersImportRows([
        [
          'Nom complet *',
          'Email (optionnel - auto si vide)',
          'Téléphone',
          'Genre (M/F)',
          'Date naissance (AAAA-MM-JJ)',
          'Nationalité',
          'Niveau',
          'Filière (optionnel)',
          'Classe',
          'Code élève (optionnel)',
          'Rôle',
          'Adresse',
        ],
        [
          'Yasmine Trabelsi',
          '',
          '98111222',
          'Femme',
          '2015-04-12',
          'Tunisienne',
          '4P',
          '',
          '4eme-A',
          '',
          'Élève',
          'Tunis',
        ],
        [
          'Nadia Staff',
          '',
          '99111222',
          'F',
          '',
          'Tunisienne',
          '',
          '',
          '',
          '',
          'Personnel',
          '',
        ],
        [
          'Karim Prof',
          'karim@ecole.tn',
          '55111222',
          'Homme',
          '',
          'Tunisienne',
          '',
          '',
          '',
          '',
          'Professeur',
          '',
        ],
      ], warnings: warnings);

      expect(warnings.length, 1);
      expect(warnings.first, contains('Nadia Staff'));
      expect(parsed.length, 2);
      expect(parsed[0]['fullName'], 'Yasmine Trabelsi');
      expect(parsed[0]['email'], isEmpty);
      expect(parsed[0]['gender'], 'F');
      expect(parsed[0]['role'], 'student');
      expect(parsed[0]['niveau'], '4P');
      expect(parsed[1]['fullName'], 'Karim Prof');
      expect(parsed[1]['role'], 'teacher');
    });

    test('parseUsersImportRows maps roles and counts warnings accurately', () {
      final warnings = <String>[];
      final parsed = parseUsersImportRows([
        ['Nom complet *', 'Email', 'Rôle', 'Genre'],
        ['Eleve Sans Mail', '', 'Élève', 'H'],
        ['Staff Sans Mail', '', 'Personnel', 'F'],
        ['Admin Valide', 'admin@ecole.tn', 'Administrateur', 'M'],
      ], warnings: warnings);

      expect(warnings.length, 1);
      expect(warnings.first, contains('Staff Sans Mail'));
      expect(parsed.length, 2);
      expect(parsed[0]['role'], 'student');
      expect(parsed[0]['gender'], 'M');
      expect(parsed[1]['role'], 'admin');
    });

    test('TeachersBulkImportView parses 8-column multi-subject and legacy 5-column formats', () {
      final eightCol = TeachersBulkImportView.parseTeacherRows([
        [
          'Nom complet *',
          'Email *',
          'Téléphone',
          'Matières',
          'Niveaux',
          'Classes',
          'App Élève',
          'Genre',
        ],
        [
          'Sami Bouazizi',
          'sami@ecole.tn',
          '22334455',
          'Mathématiques, Physique',
          '1S; 2S',
          '1S-1, 2S-M-1',
          'Non',
          'Homme',
        ],
      ]);
      expect(eightCol.length, 1);
      expect(eightCol.first['subject'], 'Mathématiques, Physique');
      expect(eightCol.first['niveaux'], '1S; 2S');
      expect(eightCol.first['classes'], '1S-1, 2S-M-1');
      expect(TeachersBulkImportView.parseVisibleFlag(eightCol.first['visibleInStudentApp']!), isFalse);

      final legacy = TeachersBulkImportView.parseTeacherRows([
        ['Leila Mansour', 'leila@ecole.tn', '21000111', 'F', 'Arabe'],
      ]);
      expect(legacy.length, 1);
      expect(legacy.first['gender'], 'F');
      expect(legacy.first['subject'], 'Arabe');
      expect(TeachersBulkImportView.parseVisibleFlag(legacy.first['visibleInStudentApp']!), isTrue);
    });
  });

  group('Admin live sessions & desktop tracking', () {
    test('readDeviceRuntimeInfo resolves host name and revocation guard catches termination', () {
      final info = readDeviceRuntimeInfo();
      expect(info.desktopName, isNotEmpty);
      expect(info.deviceLabel, isNotEmpty);
      expect(info.osName, isNotEmpty);

      expect(
        SecurityTraceHttpClient.isRevocationResponseBody(
          '{"code":"PT401","message":"401: Unauthorized - Session has been terminated by an administrator."}',
        ),
        isTrue,
      );
    });

    testWidgets(
      'AdminSessionsPanel enforces Admin vs Staff vs Console RBAC cleanly',
      (tester) async {
        await initializeDateFormatting('fr_FR');
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final now = DateTime.now().toUtc();
        final sessions = [
          {
            'id': 's-live-1',
            'school_id': 'school-1',
            'user_id': 'u-1',
            'user_full_name': 'Directeur Test',
            'user_email': 'dir@school.tn',
            'user_role': 'owner',
            'desktop_name': 'PC-DIRECTION-07',
            'windows_user': 'directeur',
            'app_mode': 'desktop_app',
            'os_name': 'Windows 11 (x64)',
            'browser_name': 'Talim Desktop',
            'ip_address': '41.224.10.5',
            'status': 'active',
            'is_revoked': false,
            'logged_in_at': now.subtract(const Duration(minutes: 10)).toIso8601String(),
            'last_seen_at': now.toIso8601String(),
          },
          {
            'id': 's-idle-2',
            'school_id': 'school-1',
            'user_id': 'u-2',
            'user_full_name': 'Secretaire Test',
            'user_email': 'sec@school.tn',
            'user_role': 'staff',
            'desktop_name': 'PC-ACCUEIL-02',
            'app_mode': 'desktop_app',
            'os_name': 'Windows 10 (x64)',
            'status': 'idle',
            'is_revoked': false,
            'logged_in_at': now.subtract(const Duration(hours: 1)).toIso8601String(),
            'last_seen_at': now.toIso8601String(),
            'inactive_at': now.subtract(const Duration(minutes: 5)).toIso8601String(),
          },
        ];

        // 1. Owner/Admin can kick ONLY Staff, while owner/admin shows Console SaaS pill
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: AdminSessionsPanel(
                  schoolId: 'school-1',
                  currentUserRole: 'owner',
                  initialSessions: sessions,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('PC-DIRECTION-07'), findsOneWidget);
        expect(find.text('PC-ACCUEIL-02'), findsOneWidget);
        expect(find.text('1 en ligne'), findsOneWidget);
        expect(find.text('1 inactif'), findsOneWidget);
        expect(find.textContaining('Inactif dès :'), findsOneWidget);
        expect(find.text('Déconnecter'), findsOneWidget);
        expect(find.text('Console SaaS'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. Staff sees read-only notice and CANNOT kick anyone out
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: AdminSessionsPanel(
                  schoolId: 'school-1',
                  currentUserRole: 'staff',
                  initialSessions: sessions,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Rôle Staff (lecture seule)'), findsOneWidget);
        expect(find.text('Déconnecter'), findsNothing);
        expect(tester.takeException(), isNull);

        // 3. Super admin can kick everyone
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: AdminSessionsPanel(
                  schoolId: 'school-1',
                  currentUserRole: 'super_admin',
                  initialSessions: sessions,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Déconnecter'), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Redesigned AddAdminModal, ModernAnimatedSwitch, and Backup models', () {
    testWidgets(
      'AddAdminModal matches modern UserFormDialog styling and switches Admin vs Staff guidance',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: AddAdminModal(schoolId: 'school-1'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Ajouter un administrateur'), findsOneWidget);
        expect(find.text('IDENTITÉ & CONNEXION'), findsOneWidget);
        expect(find.text('RÔLE & SÉCURITÉ'), findsOneWidget);
        expect(find.text('GÉNÉRER'), findsOneWidget);
        expect(find.text('Annuler'), findsOneWidget);
        expect(find.text('Créer le compte'), findsOneWidget);
        expect(find.textContaining('supprimer et déconnecter les comptes Staff'), findsOneWidget);

        // Open modern role dropdown and pick Staff
        await tester.tap(find.text('Administrateur').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Staff / Secrétariat').last);
        await tester.pumpAndSettle();

        expect(find.textContaining('ne peut déconnecter ni supprimer aucun autre membre'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('ModernAnimatedSwitch toggles teacher visibility value cleanly', (tester) async {
      bool current = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (ctx, setState) => Center(
                child: ModernAnimatedSwitch(
                  value: current,
                  onChanged: (v) => setState(() => current = v),
                ),
              ),
            ),
          ),
        ),
      );
      expect(current, isTrue);
      await tester.tap(find.byType(ModernAnimatedSwitch));
      await tester.pumpAndSettle();
      expect(current, isFalse);
    });

    test('BackupConfig & BackupItem parse all schedule cycles and summaries accurately', () {
      expect(BackupConfig(cycle: '6h').cycleLabel, 'Toutes les 6 heures');
      expect(BackupConfig(cycle: '12h').cycleLabel, 'Toutes les 12 heures');
      expect(BackupConfig(cycle: 'daily').cycleLabel, 'Quotidienne');
      expect(BackupConfig(cycle: 'weekly').cycleLabel, 'Hebdomadaire');
      expect(BackupConfig(cycle: 'monthly').cycleLabel, 'Mensuelle');

      final item = BackupItem.fromJson({
        'id': 'bkp-1',
        'filename': 'backup_school_1.json',
        'school_id': 'sch-1',
        'trigger_type': 'scheduled',
        'cycle': '6h',
        'created_at': '2026-12-17T10:00:00Z',
        'size_bytes': 204800,
        'summary': {
          'students': 124,
          'teachers': 12,
          'classes': 7,
          'grades': 340,
        },
      });
      expect(item.triggerLabel, 'Auto');
      expect(item.formattedSize, '200.0 KB');
      expect(item.summaryLine, '124 élève(s) • 12 prof(s) • 7 classe(s) • 340 note(s)');

      final pre = BackupItem(
        id: 'bkp-2',
        filename: 'pre_restore.json',
        schoolId: 'sch-1',
        triggerType: 'pre_restore',
        createdAt: DateTime(2026, 12, 17),
        sizeBytes: 512,
      );
      expect(pre.triggerLabel, 'Pré-restauration');
      expect(pre.formattedSize, '512 B');
    });
  });
}
