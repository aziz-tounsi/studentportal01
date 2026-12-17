import 'package:admin_dashboard/data/models/class_model.dart';
import 'package:admin_dashboard/data/models/user_model.dart';
import 'package:admin_dashboard/data/services/school_branding_service.dart';
import 'package:admin_dashboard/models/curriculum_models.dart';
import 'package:admin_dashboard/presentation/providers/auth_provider.dart';
import 'package:admin_dashboard/presentation/providers/password_reset_badge_provider.dart';
import 'package:admin_dashboard/presentation/providers/users_provider.dart';
import 'package:admin_dashboard/presentation/screens/users/simple_bulk_import_screen.dart';
import 'package:admin_dashboard/presentation/screens/users/user_form_dialog.dart';
import 'package:admin_dashboard/presentation/screens/users/users_screen.dart';
import 'package:admin_dashboard/presentation/widgets/admin_bulk_import_view.dart';
import 'package:admin_dashboard/presentation/widgets/entity_bulk_import_views.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

class _FakeUsersAuthNotifier extends AuthNotifier {
  @override
  AdminAuthState build() => AdminAuthState(
        isLoading: false,
        isAuthenticated: true,
        accessVerified: true,
        user: UserModel(
          id: 'admin-1',
          schoolId: 'school-1',
          email: 'dir@ecole.tn',
          fullName: 'Directeur',
          role: 'admin',
          isActive: true,
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
      );
}

class _FakeUsersNotifier extends UsersNotifier {
  final UsersState _seed;
  _FakeUsersNotifier(this._seed);

  @override
  Future<UsersState> build() async => _seed;
}

Rect _findStepCardRect(WidgetTester tester, String stepTitle) {
  final titleFinder = find.text(stepTitle);
  expect(titleFinder, findsOneWidget);
  final containers = find.ancestor(
    of: titleFinder,
    matching: find.byType(Container),
  );
  // First ancestor Container with white BoxDecoration & borderRadius 12 is the step card
  final cardFinder = containers.evaluate().firstWhere((el) {
    final w = el.widget as Container;
    final dec = w.decoration;
    return dec is BoxDecoration && dec.color == Colors.white;
  });
  return tester.getRect(find.byElementPredicate((e) => e == cardFinder));
}

void main() {
  group('UserFormDialog class filtering by Niveau and Filière', () {
    final n1s = NiveauModel(
      id: 'niv-1s',
      code: '1S',
      name: '1ère année secondaire',
      cycle: 'secondaire',
      orderIndex: 4,
      hasSections: false,
    );
    final n2s = NiveauModel(
      id: 'niv-2s',
      code: '2S',
      name: '2ème année secondaire',
      cycle: 'secondaire',
      orderIndex: 5,
      hasSections: true,
    );
    final secM = SectionModel(
      id: 'sec-m',
      code: 'M',
      name: 'Mathématiques',
      shortName: 'Math',
    );
    final secSE = SectionModel(
      id: 'sec-se',
      code: 'SE',
      name: 'Sciences Expérimentales',
      shortName: 'Sc.Exp',
    );
    final secST = SectionModel(
      id: 'sec-st',
      code: 'ST',
      name: 'Sciences Techniques',
      shortName: 'Tech',
    );

    final classes = [
      ClassModel(
        id: 'c-1s-1',
        schoolId: 's1',
        name: '1S-1',
        gradeLevelId: 'niv-1s',
      ),
      ClassModel(
        id: 'c-2s-m-1',
        schoolId: 's1',
        name: '2S-M-1',
        gradeLevelId: 'niv-2s',
        sectionId: 'sec-m',
        sectionName: 'Mathématiques',
      ),
      ClassModel(
        id: 'c-2s-se-1',
        schoolId: 's1',
        name: '2S-SE-1',
        gradeLevelId: 'niv-2s',
        sectionId: 'sec-se',
        sectionName: 'Sciences Expérimentales',
      ),
      ClassModel(
        id: 'c-2s-st-1',
        schoolId: 's1',
        name: '2S-ST-1',
        gradeLevelId: 'niv-2s',
        sectionId: 'sec-st',
        sectionName: 'Sciences Techniques',
      ),
    ];

    test('returns empty until required niveau and filière are selected', () {
      expect(
        UserFormDialog.filterClassesForSelection(
          allClasses: classes,
          selectedNiveau: null,
          requiresFiliere: false,
          selectedSection: null,
        ),
        isEmpty,
      );

      expect(
        UserFormDialog.filterClassesForSelection(
          allClasses: classes,
          selectedNiveau: n2s,
          requiresFiliere: true,
          selectedSection: null,
        ),
        isEmpty,
      );
    });

    test('filters strictly to classes in chosen niveau and filière', () {
      final res1s = UserFormDialog.filterClassesForSelection(
        allClasses: classes,
        selectedNiveau: n1s,
        requiresFiliere: false,
        selectedSection: null,
      );
      expect(res1s.map((c) => c.name), ['1S-1']);

      final res2sSE = UserFormDialog.filterClassesForSelection(
        allClasses: classes,
        selectedNiveau: n2s,
        requiresFiliere: true,
        selectedSection: secSE,
      );
      expect(res2sSE.map((c) => c.name), ['2S-SE-1']);
    });

    test('normalizes legacy T/E/I section codes to DB ST/EG/SI codes', () {
      expect(
        UserFormDialog.normalizeSectionCode('T', [secM, secSE, secST]),
        'ST',
      );
      expect(
        UserFormDialog.normalizeSectionCode('se', [secM, secSE, secST]),
        'SE',
      );
    });
  });

  test('AdminBulkImportView.splitCsvLine parses commas, semicolons, and quotes', () {
    expect(
      AdminBulkImportView.splitCsvLine('Karim Mansouri,karim@ecole.tn,"Math, Algo"'),
      ['Karim Mansouri', 'karim@ecole.tn', 'Math, Algo'],
    );
    expect(
      AdminBulkImportView.splitCsvLine('3ème Math 1;3S;M;Salle 204;32'),
      ['3ème Math 1', '3S', 'M', 'Salle 204', '32'],
    );
  });

  testWidgets(
      'SimpleBulkImportScreen renders left return icon, 40px download button, equal-height Step 3 card, and no bottom note',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var backTapped = false;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SimpleBulkImportScreen(
              onBack: () => backTapped = true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Importation en Masse'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
    expect(find.text('Retour à la liste'), findsNothing);
    expect(find.textContaining('Conseil :'), findsNothing);

    final downloadBtnFinder = find.ancestor(
      of: find.text('Télécharger .XLSX'),
      matching: find.byType(ElevatedButton),
    );
    expect(downloadBtnFinder, findsOneWidget);
    final downloadBtnSize = tester.getSize(downloadBtnFinder);
    expect(downloadBtnSize.height, 40.0);
    expect(downloadBtnSize.width, lessThan(296.0));

    // Verify Step 3 card top & bottom match Step 1 top & Step 2 bottom
    final step1Rect = _findStepCardRect(tester, 'Télécharger le modèle');
    final step2Rect = _findStepCardRect(tester, 'Colonnes requises');
    final step3Rect = _findStepCardRect(tester, 'Téléverser le fichier');

    expect(step3Rect.top, closeTo(step1Rect.top, 0.5));
    expect(step3Rect.bottom, closeTo(step2Rect.bottom, 0.5));
    expect(
      step3Rect.height,
      closeTo(step2Rect.bottom - step1Rect.top, 0.5),
    );

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    expect(backTapped, isTrue);
  });

  group('Entity Bulk Import Views match Users UI kit and equal-height Step 3 card', () {
    final cases = <String, Widget Function(VoidCallback onBack)>{
      'Teachers': (onBack) => TeachersBulkImportView(onBack: onBack),
      'Classes': (onBack) => ClassesBulkImportView(onBack: onBack),
      'Subjects': (onBack) => SubjectsBulkImportView(onBack: onBack),
      'Absences': (onBack) => AbsencesBulkImportView(onBack: onBack),
      'Results': (onBack) => ResultsBulkImportView(onBack: onBack),
    };

    for (final entry in cases.entries) {
      testWidgets('${entry.key} bulk import renders kit layout and aligned card heights',
          (tester) async {
        tester.view.physicalSize = const Size(1440, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var backCalled = false;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: entry.value(() => backCalled = true),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Importation en Masse'), findsOneWidget);
        expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
        expect(find.text('Retour à la liste'), findsNothing);
        expect(find.textContaining('Conseil :'), findsNothing);

        final downloadBtnFinder = find.ancestor(
          of: find.text('Télécharger .XLSX'),
          matching: find.byType(ElevatedButton),
        );
        expect(tester.getSize(downloadBtnFinder).height, 40.0);

        final step1Rect = _findStepCardRect(tester, 'Télécharger le modèle');
        final step2Rect = _findStepCardRect(tester, 'Colonnes requises');
        final step3Rect = _findStepCardRect(tester, 'Téléverser le fichier');

        expect(step3Rect.top, closeTo(step1Rect.top, 0.5));
        expect(step3Rect.bottom, closeTo(step2Rect.bottom, 0.5));

        await tester.tap(find.byIcon(Icons.arrow_back_rounded));
        expect(backCalled, isTrue);
      });
    }
  });

  group('UsersScreen responsive column widths', () {
    test('UsersTableColumns fills full width on desktop and preserves readable minimums when narrow', () {
      final wideStudent = UsersTableColumns.compute(1400.0, isStudent: true);
      expect(wideStudent.totalWidth, 1400.0);
      expect(wideStudent.natW, greaterThan(124.0));
      final wideSum =
          wideStudent.checkboxW +
          wideStudent.nameW +
          wideStudent.genreW +
          wideStudent.dobW +
          wideStudent.natW +
          wideStudent.niveauW +
          wideStudent.classeW +
          wideStudent.codeW +
          wideStudent.phoneW +
          wideStudent.createdW +
          wideStudent.actionsW;
      expect(wideSum, closeTo(1400.0, 0.001));

      final narrowStudent = UsersTableColumns.compute(920.0, isStudent: true);
      expect(narrowStudent.totalWidth, 1108.0);
      expect(narrowStudent.natW, 116.0);

      final wideStaff = UsersTableColumns.compute(1400.0, isStudent: false);
      expect(wideStaff.totalWidth, 1400.0);
      final staffSum =
          wideStaff.checkboxW +
          wideStaff.nameW +
          wideStaff.roleW +
          wideStaff.phoneW +
          wideStaff.createdW +
          wideStaff.actionsW;
      expect(staffSum, closeTo(1400.0, 0.001));
    });

    testWidgets(
      'UsersScreen renders NATIONALITÉ on a single line and fills table width without trailing gap',
      (WidgetTester tester) async {
        await initializeDateFormatting('fr_FR');
        tester.view.physicalSize = const Size(1600, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final student = UserModel(
          id: 'stu-1',
          schoolId: 'school-1',
          email: 'amina@ecole.tn',
          fullName: 'Amina Ben Ali',
          role: 'student',
          gender: 'F',
          dateOfBirth: DateTime(2010, 5, 14),
          nationality: 'Tunisienne',
          niveauCode: '2S',
          className: '2S-M-1',
          studentCode: 'STU-2026-001',
          phone: '+216 98 123 456',
          isActive: true,
          createdAt: DateTime(2026, 9, 1),
          updatedAt: DateTime(2026, 9, 1),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(() => _FakeUsersAuthNotifier()),
              usersProvider.overrideWith(
                () => _FakeUsersNotifier(UsersState(users: [student])),
              ),
              pendingPasswordResetCountProvider.overrideWith((_) async => 0),
              currentSchoolBrandingProvider.overrideWith(
                (_) async => {'id': 'school-1', 'name': 'Al Bayan'},
              ),
            ],
            child: const MaterialApp(home: UsersScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final natFinder = find.text('NATIONALITÉ');
        expect(natFinder, findsOneWidget);
        // Header height for a single 11px uppercase line must stay compact (< 22px, not 2-line wrapped)
        expect(tester.getSize(natFinder).height, lessThan(22.0));

        // DataTable must expand to fill the full width of the surrounding card
        final dataTableRect = tester.getRect(find.byType(DataTable));
        final crHeaderRect = tester.getRect(find.text('CRÉÉ LE'));
        expect(dataTableRect.right, greaterThan(1540.0));
        expect(dataTableRect.right - crHeaderRect.right, lessThan(110.0));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
