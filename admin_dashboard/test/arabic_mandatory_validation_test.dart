import 'package:admin_dashboard/data/models/academic_models.dart';
import 'package:admin_dashboard/data/models/user_model.dart';
import 'package:admin_dashboard/data/services/school_branding_service.dart';
import 'package:admin_dashboard/presentation/providers/auth_provider.dart';
import 'package:admin_dashboard/presentation/providers/grade_levels_provider.dart';
import 'package:admin_dashboard/presentation/providers/password_reset_badge_provider.dart';
import 'package:admin_dashboard/presentation/screens/grade_levels/grade_levels_screen.dart';
import 'package:admin_dashboard/presentation/widgets/results/grading_config_dialog.dart';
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

class _TrackingGradeLevelsNotifier extends GradeLevelsNotifier {
  ExamTypeModel? lastAddedExamType;

  @override
  Future<GradeLevelsState> build() async => GradeLevelsState(
        gradeLevels: const [],
        sections: const [],
        examTypes: const [],
      );

  @override
  Future<void> addExamType(ExamTypeModel examType) async {
    lastAddedExamType = examType;
    state = AsyncData(
      GradeLevelsState(
        gradeLevels: const [],
        sections: const [],
        examTypes: [examType],
      ),
    );
  }
}

void main() {
  testWidgets(
    'GradeLevelsScreen ExamType dialog blocks saving empty Arabic name and saves when filled',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final trackingNotifier = _TrackingGradeLevelsNotifier();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(() => _FakeAuthNotifier()),
            gradeLevelsProvider.overrideWith(() => trackingNotifier),
            pendingPasswordResetCountProvider.overrideWith((_) async => 0),
            currentSchoolBrandingProvider.overrideWith(
              (_) async => {'id': 'school-1', 'name': 'École Horizon'},
            ),
          ],
          child: const MaterialApp(home: GradeLevelsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Ajouter Type d'examen"));
      await tester.pumpAndSettle();

      expect(find.text("Ajouter un Type d'Examen"), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Ex: Devoir, Composition, Lecture'),
        'Devoir de Contrôle',
      );
      await tester.pump();

      await tester.tap(find.text('Ajouter le type'));
      await tester.pumpAndSettle();

      expect(find.text('Le nom en arabe est obligatoire'), findsOneWidget);
      expect(trackingNotifier.lastAddedExamType, isNull);

      await tester.enterText(
        find.widgetWithText(TextField, 'Ex: القراءة، التواصل الشفوي والمحفوظات'),
        'فرض مراقبة',
      );
      await tester.pump();

      await tester.tap(find.text('Ajouter le type'));
      await tester.pumpAndSettle();

      expect(trackingNotifier.lastAddedExamType, isNotNull);
      expect(trackingNotifier.lastAddedExamType!.nameAr, 'فرض مراقبة');
    },
  );

  testWidgets(
    'GradingConfigDialog exam type editor requires non-empty Arabic name',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GradingConfigDialog(
              onSave: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text("Types d'Examens"));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ajouter'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Code *'),
        'TP1',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Nom complet *'),
        'Travaux Pratiques',
      );
      await tester.pump();

      final saveDialogBtn = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Enregistrer'),
      );
      await tester.tap(saveDialogBtn);
      await tester.pumpAndSettle();

      expect(
        find.text('Le code, le nom et le nom en arabe sont obligatoires.'),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Nom (Arabe) *'),
        'أشغال تطبيقية',
      );
      await tester.pump();

      await tester.tap(saveDialogBtn);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      await tester.drag(find.byType(ReorderableListView), const Offset(0, -350));
      await tester.pumpAndSettle();
      expect(find.text('TP1'), findsOneWidget);
      expect(find.text('Travaux Pratiques'), findsOneWidget);
    },
  );
}
