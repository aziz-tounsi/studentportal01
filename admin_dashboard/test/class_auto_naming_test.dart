import 'package:admin_dashboard/core/utils/class_name_helper.dart';
import 'package:admin_dashboard/data/models/academic_models.dart';
import 'package:admin_dashboard/data/models/class_model.dart';
import 'package:admin_dashboard/data/models/user_model.dart';
import 'package:admin_dashboard/data/services/school_branding_service.dart';
import 'package:admin_dashboard/presentation/providers/auth_provider.dart';
import 'package:admin_dashboard/presentation/providers/classes_provider.dart';
import 'package:admin_dashboard/presentation/providers/grade_levels_provider.dart';
import 'package:admin_dashboard/presentation/providers/password_reset_badge_provider.dart';
import 'package:admin_dashboard/presentation/screens/classes/class_form_dialog.dart';
import 'package:admin_dashboard/presentation/screens/grade_levels/grade_levels_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAuthNotifier extends AuthNotifier {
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

class _FakeClassesNotifier extends ClassesNotifier {
  final ClassesState _seed;
  String? lastCreatedName;

  _FakeClassesNotifier(this._seed);

  @override
  Future<ClassesState> build() async => _seed;

  @override
  Future<void> create({
    required String name,
    String? groupId,
    String? gradeLevelId,
    String? sectionId,
    String? room,
    int? capacity,
  }) async {
    lastCreatedName = name;
  }
}

class _FakeGradeLevelsNotifier extends GradeLevelsNotifier {
  final GradeLevelsState _seed;
  String? lastAddedClassName;

  _FakeGradeLevelsNotifier(this._seed);

  @override
  Future<GradeLevelsState> build() async => _seed;

  @override
  Future<void> addClass({
    required String name,
    required String gradeLevelId,
    String? sectionId,
  }) async {
    lastAddedClassName = name;
  }
}

void main() {
  group('ClassNameHelper', () {
    test('generates non-repetitive names across levels, sections, and gaps', () {
      expect(
        ClassNameHelper.generateNextClassName(
          gradeCode: '1P',
          existingNames: const [],
        ),
        '1P-1',
      );

      // Even if 7B-1 was deleted leaving only 7B-2, it avoids repeating 7B-2
      expect(
        ClassNameHelper.generateNextClassName(
          gradeCode: '7B',
          existingNames: const ['7B-2', '7B-3'],
        ),
        '7B-1',
      );

      // Normal case progression skipping taken names (case-insensitive)
      expect(
        ClassNameHelper.generateNextClassName(
          gradeCode: '2S',
          sectionCode: 'M',
          existingNames: const ['2s-m-1', '2S-M-2'],
        ),
        '2S-M-3',
      );
    });

    test('isDuplicateName detects case/space duplicates and honors excludeName', () {
      const existing = ['1P-1', '2S-M-1', '7B-Pilote'];

      expect(ClassNameHelper.isDuplicateName('  2s-m-1 ', existing), isTrue);
      expect(ClassNameHelper.isDuplicateName('2S-M-2', existing), isFalse);
      expect(
        ClassNameHelper.isDuplicateName(
          '1P-1',
          existing,
          excludeName: '1P-1',
        ),
        isFalse,
      );
    });
  });

  group('ClassFormDialog auto-naming and manual override', () {
    testWidgets(
      'auto-generates non-repetitive name by niveau & filière and allows manual edits while blocking duplicates',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secMath = SectionModel(id: 'sec-m', name: 'Mathématiques', code: 'M');
        final secSci = SectionModel(
          id: 'sec-se',
          name: 'Sciences Expérimentales',
          code: 'SE',
        );

        final gradePrimaire = GradeLevelModel(
          id: 'gl-1p',
          name: '1ère année primaire',
          code: '1P',
          levelType: 'primaire',
          orderIndex: 1,
        );
        final grade2S = GradeLevelModel(
          id: 'gl-2s',
          name: '2ème année secondaire',
          code: '2S',
          levelType: 'secondaire',
          hasSections: true,
          orderIndex: 11,
          sections: [secMath, secSci],
        );

        final classesNotifier = _FakeClassesNotifier(
          ClassesState(
            classes: [
              ClassModel(
                id: 'c-1',
                schoolId: 'school-1',
                name: '1P-1',
                gradeLevelId: 'gl-1p',
              ),
              ClassModel(
                id: 'c-2',
                schoolId: 'school-1',
                name: '2S-M-1',
                gradeLevelId: 'gl-2s',
                sectionId: 'sec-m',
              ),
            ],
          ),
        );

        final gradeLevelsNotifier = _FakeGradeLevelsNotifier(
          GradeLevelsState(
            gradeLevels: [gradePrimaire, grade2S],
            sections: [secMath, secSci],
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(() => _FakeAuthNotifier()),
              classesProvider.overrideWith(() => classesNotifier),
              gradeLevelsProvider.overrideWith(() => gradeLevelsNotifier),
            ],
            child: const MaterialApp(
              home: Scaffold(body: ClassFormDialog()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Pick 1ère année primaire -> auto-fills 1P-2 (skipping existing 1P-1)
        await tester.tap(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('1ère année primaire (École Primaire)').last);
        await tester.pumpAndSettle();

        TextFormField nameField() => tester
            .widgetList<TextFormField>(find.byType(TextFormField))
            .first;
        expect(nameField().controller!.text, '1P-2');

        // 2. Switch to 2ème année secondaire + Mathématiques -> auto-fills 2S-M-2
        await tester.tap(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('2ème année secondaire (Secondaire)').last);
        await tester.pumpAndSettle();
        expect(nameField().controller!.text, '2S-1');

        await tester.tap(find.byType(DropdownButtonFormField<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mathématiques').last);
        await tester.pumpAndSettle();
        expect(nameField().controller!.text, '2S-M-2');

        // 3. Typing an existing duplicate name triggers inline duplicate error
        await tester.enterText(
          find.byType(TextFormField).first,
          '2S-M-1',
        );
        await tester.pumpAndSettle();
        expect(find.text('Ce nom de classe existe déjà'), findsOneWidget);

        // 4. Switching filière after manual edit preserves admin's custom name
        await tester.enterText(
          find.byType(TextFormField).first,
          '2S-M-Pilote',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byType(DropdownButtonFormField<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sciences Expérimentales').last);
        await tester.pumpAndSettle();
        expect(nameField().controller!.text, '2S-M-Pilote');

        // 5. Clicking auto-name toggle restores non-repetitive generated name (2S-SE-1)
        await tester.tap(find.byIcon(Icons.edit));
        await tester.pumpAndSettle();
        expect(nameField().controller!.text, '2S-SE-1');

        // 6. Admin custom change submits cleanly
        await tester.enterText(
          find.byType(TextFormField).first,
          '2S-SE-Excellence',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Créer'));
        await tester.pumpAndSettle();
        expect(classesNotifier.lastCreatedName, '2S-SE-Excellence');
      },
    );
  });

  group('GradeLevelsScreen._showClassDialog auto-naming', () {
    testWidgets(
      'pre-fills non-repetitive name by niveau & filière, validates duplicates, and preserves admin edits',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1440, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secMath = SectionModel(id: 'sec-m', name: 'Mathématiques', code: 'M');
        final secSci = SectionModel(
          id: 'sec-se',
          name: 'Sciences Expérimentales',
          code: 'SE',
        );

        final grade2S = GradeLevelModel(
          id: 'gl-2s',
          name: '2ème année secondaire',
          code: '2S',
          levelType: 'secondaire',
          hasSections: true,
          orderIndex: 11,
          sections: [secMath, secSci],
          classes: [
            ClassSummary(
              id: 'c-2',
              name: '2S-M-1',
              sectionId: 'sec-m',
            ),
          ],
        );

        final classesNotifier = _FakeClassesNotifier(
          ClassesState(
            classes: [
              ClassModel(
                id: 'c-2',
                schoolId: 'school-1',
                name: '2S-M-1',
                gradeLevelId: 'gl-2s',
                sectionId: 'sec-m',
              ),
            ],
          ),
        );
        final gradeLevelsNotifier = _FakeGradeLevelsNotifier(
          GradeLevelsState(
            gradeLevels: [grade2S],
            sections: [secMath, secSci],
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(() => _FakeAuthNotifier()),
              classesProvider.overrideWith(() => classesNotifier),
              gradeLevelsProvider.overrideWith(() => gradeLevelsNotifier),
              pendingPasswordResetCountProvider.overrideWith((_) async => 0),
              currentSchoolBrandingProvider.overrideWith(
                (_) async => {'id': 'school-1', 'name': 'École Horizon'},
              ),
            ],
            child: const MaterialApp(home: GradeLevelsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Open Nouvelle Classe dialog from the grade row
        await tester.tap(find.text('Nouvelle classe').first);
        await tester.pumpAndSettle();

        final dialogNameFinder = find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        );
        TextField dialogNameField() =>
            tester.widget<TextField>(dialogNameFinder);

        expect(dialogNameField().controller!.text, '2S-1');

        final dialogDropdownFinder = find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(DropdownButton<String>),
        );

        // Selecting Mathématiques skips existing 2S-M-1 -> generates 2S-M-2
        await tester.tap(dialogDropdownFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mathématiques').last);
        await tester.pumpAndSettle();
        expect(dialogNameField().controller!.text, '2S-M-2');

        // Typing existing duplicate name triggers inline error
        await tester.enterText(dialogNameFinder, '2S-M-1');
        await tester.pumpAndSettle();
        expect(find.text('Ce nom de classe existe déjà'), findsOneWidget);

        // Editing manually preserves custom name when switching filière
        await tester.enterText(dialogNameFinder, '2S-M-Custom');
        await tester.pumpAndSettle();
        await tester.tap(dialogDropdownFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sciences Expérimentales').last);
        await tester.pumpAndSettle();
        expect(dialogNameField().controller!.text, '2S-M-Custom');

        // Re-enabling auto-generation restores non-repetitive name (2S-SE-1)
        await tester.tap(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.byIcon(Icons.edit),
          ),
        );
        await tester.pumpAndSettle();
        expect(dialogNameField().controller!.text, '2S-SE-1');

        // Admin overrides and creates class cleanly
        await tester.enterText(dialogNameFinder, '2S-SE-Custom');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Créer la classe'));
        await tester.pumpAndSettle();
        expect(gradeLevelsNotifier.lastAddedClassName, '2S-SE-Custom');
      },
    );
  });
}
