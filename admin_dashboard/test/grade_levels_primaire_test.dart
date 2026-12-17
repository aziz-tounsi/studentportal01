import 'package:admin_dashboard/data/models/academic_models.dart';
import 'package:admin_dashboard/data/models/user_model.dart';
import 'package:admin_dashboard/presentation/providers/auth_provider.dart';
import 'package:admin_dashboard/presentation/providers/grade_levels_provider.dart';
import 'package:admin_dashboard/presentation/providers/password_reset_badge_provider.dart';
import 'package:admin_dashboard/presentation/screens/grade_levels/grade_levels_screen.dart';
import 'package:admin_dashboard/data/services/school_branding_service.dart';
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

class _FakeGradeLevelsNotifier extends GradeLevelsNotifier {
  final GradeLevelsState _seedState;
  _FakeGradeLevelsNotifier(this._seedState);

  @override
  Future<GradeLevelsState> build() async => _seedState;
}

GradeLevelsState _buildSampleState() {
  final sections = [
    SectionModel(id: 'sec-m', name: 'Mathématiques', code: 'M'),
    SectionModel(id: 'sec-se', name: 'Sciences Expérimentales', code: 'SE'),
    SectionModel(id: 'sec-st', name: 'Sciences Techniques', code: 'ST'),
    SectionModel(id: 'sec-eg', name: 'Économie et Gestion', code: 'EG'),
    SectionModel(id: 'sec-l', name: 'Lettres', code: 'L'),
    SectionModel(id: 'sec-si', name: 'Sciences de l\'Informatique', code: 'SI'),
  ];

  final grades = [
    GradeLevelModel(
      id: 'n-1p',
      name: '1ère année primaire',
      code: '1P',
      levelType: 'primaire',
      orderIndex: 1,
    ),
    GradeLevelModel(
      id: 'n-6p',
      name: '6ème année primaire',
      code: '6P',
      levelType: 'primaire',
      orderIndex: 6,
    ),
    GradeLevelModel(
      id: 'n-7b',
      name: '7ème année de base',
      code: '7B',
      levelType: 'college',
      orderIndex: 7,
    ),
    GradeLevelModel(
      id: 'n-1s',
      name: '1ère année secondaire',
      code: '1S',
      levelType: 'secondaire',
      hasSections: false,
      orderIndex: 10,
    ),
    GradeLevelModel(
      id: 'n-4s',
      name: '4ème année (Bac)',
      code: '4S',
      levelType: 'secondaire',
      hasSections: true,
      orderIndex: 13,
      sections: sections,
    ),
  ];

  return GradeLevelsState(gradeLevels: grades, sections: sections);
}

void main() {
  group('École Primaire & Cycle Presets Model + UI', () {
    test('GradeLevelModel parses and serializes primaire without school_id', () {
      final model = GradeLevelModel.fromJson({
        'id': 'p1-id',
        'name': '1ère année primaire',
        'code': '1P',
        'cycle': 'primaire',
        'has_sections': false,
        'display_order': 1,
      });

      expect(model.levelType, 'primaire');
      expect(model.levelTypeLabel, 'École Primaire');

      final json = model.toJson();
      expect(json.containsKey('school_id'), isFalse);
      expect(json['cycle'], 'primaire');
      expect(json['has_sections'], isFalse);
      expect(json['display_order'], 1);
    });

    test('EducationCyclePresets covers 6 primaire, 3 college, and 4 lycee levels', () {
      final primaire = EducationCyclePresets.forLevelType('primaire');
      final college = EducationCyclePresets.forLevelType('college');
      final secondaire = EducationCyclePresets.forLevelType('secondaire');

      expect(primaire.map((e) => e.code).toList(), [
        '1P',
        '2P',
        '3P',
        '4P',
        '5P',
        '6P',
      ]);
      expect(college.map((e) => e.code).toList(), ['7B', '8B', '9B']);
      expect(secondaire.map((e) => e.code).toList(), ['1S', '2S', '3S', '4S']);
      expect(secondaire.where((e) => e.hasSections).map((e) => e.code).toList(), [
        '2S',
        '3S',
        '4S',
      ]);
    });

    testWidgets(
      'GradeLevelsScreen renders École Primaire card and Add Niveau dialog cascades presets cleanly per cycle',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1440, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final sampleState = _buildSampleState();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(() => _FakeAuthNotifier()),
              gradeLevelsProvider.overrideWith(
                () => _FakeGradeLevelsNotifier(sampleState),
              ),
              pendingPasswordResetCountProvider.overrideWith((_) async => 0),
              currentSchoolBrandingProvider.overrideWith(
                (_) async => {'id': 'school-1', 'name': 'École Horizon'},
              ),
            ],
            child: const MaterialApp(home: GradeLevelsScreen()),
          ),
        );

        await tester.pumpAndSettle();

        // Cycle cards rendered for all 3 cycles
        expect(find.text('École Primaire'), findsOneWidget);
        expect(find.text('Collège'), findsOneWidget);
        expect(find.text('Lycée (Secondaire)'), findsOneWidget);

        // Open Ajouter -> Ajouter Niveau (PopupMenuButton wraps child in IgnorePointer)
        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ajouter Niveau'));
        await tester.pumpAndSettle();

        // Default cycle is École Primaire -> shows 6 primary niveaux
        expect(find.text('6 niveaux (1ère → 6ème primaire)'), findsOneWidget);
        expect(find.text('1ère Primaire'), findsOneWidget);
        expect(find.text('6ème Primaire'), findsOneWidget);

        // Switch Type d'enseignement -> Collège
        await tester.tap(find.text('École Primaire').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Collège (Enseignement de Base)').last);
        await tester.pumpAndSettle();

        expect(find.text('3 niveaux (7ème, 8ème, 9ème)'), findsOneWidget);
        expect(find.text('7ème'), findsOneWidget);
        expect(find.text('8ème'), findsOneWidget);
        expect(find.text('9ème'), findsOneWidget);

        // Switch Type d'enseignement -> Lycée (Secondaire)
        await tester.tap(find.text('Collège (Enseignement de Base)').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lycée (Secondaire)').last);
        await tester.pumpAndSettle();

        expect(find.text('1ère Secondaire'), findsOneWidget);
        expect(find.text('2ème (Toutes filières)'), findsOneWidget);
        expect(find.text('3ème (Toutes filières)'), findsOneWidget);
        expect(find.text('Bac (Toutes filières)'), findsOneWidget);

        // Selecting 2ème (Toutes filières) displays all 6 filières pre-selected
        await tester.tap(find.text('2ème (Toutes filières)'));
        await tester.pumpAndSettle();
        expect(find.text('Filières (6/6)'), findsOneWidget);
        expect(find.text('Mathématiques'), findsWidgets);
        expect(find.text('Sciences de l\'Informatique'), findsWidgets);
      },
    );
  });
}
