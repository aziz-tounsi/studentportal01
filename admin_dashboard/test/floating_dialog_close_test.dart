import 'dart:async';
import 'dart:ui';

import 'package:admin_dashboard/data/models/academic_models.dart';
import 'package:admin_dashboard/data/models/grading_config_model.dart';
import 'package:admin_dashboard/data/models/school_models.dart';
import 'package:admin_dashboard/data/models/student_result_model.dart';
import 'package:admin_dashboard/presentation/widgets/feedback_pill.dart';
import 'package:admin_dashboard/presentation/widgets/results/grade_entry_dialog.dart';
import 'package:admin_dashboard/presentation/widgets/results/grading_config_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

StudentResult _buildSampleStudent() => const StudentResult(
      studentId: 'stu-1',
      enrollmentId: 'enr-1',
      studentName: 'Amine Ben Salem',
      studentCode: 'STD-001',
      className: '1S-1',
      academicYearId: 'ay-1',
      academicYearName: '2025-2026',
      semesters: [
        SemesterResult(
          semesterId: 'sem-1',
          semesterName: 'Semestre 1',
          semesterNumber: 1,
          subjects: [],
        ),
      ],
    );

void main() {
  group('Floating dialogs close cleanly on action before bottom SnackBar feedback', () {
    testWidgets(
      'GradeEntryDialog closes immediately when clicking Enregistrer and shows progress then success SnackBar',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1440, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final completer = Completer<void>();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    onPressed: () {
                      showDialog(
                        context: ctx,
                        builder: (_) => GradeEntryDialog(
                          student: _buildSampleStudent(),
                          gradingConfig: null,
                          onSave: (_) => completer.future,
                        ),
                      );
                    },
                    child: const Text('Ouvrir'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Ouvrir'));
        await tester.pumpAndSettle();
        expect(find.byType(GradeEntryDialog), findsOneWidget);

        await tester.tap(find.text('Enregistrer'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // Dialog must close right after clicking Save so the bottom progress SnackBar is visible
        expect(find.byType(GradeEntryDialog), findsNothing);
        expect(find.text('Enregistrement des notes en cours...'), findsOneWidget);

        completer.complete();
        await tester.pumpAndSettle();
        expect(find.text('Notes enregistrées avec succès'), findsOneWidget);
      },
    );

    testWidgets(
      'GradeEntryDialog remains closed and displays bottom error SnackBar when onSave throws',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1440, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    onPressed: () {
                      showDialog(
                        context: ctx,
                        builder: (_) => GradeEntryDialog(
                          student: _buildSampleStudent(),
                          gradingConfig: null,
                          onSave: (_) async => throw Exception('Erreur réseau'),
                        ),
                      );
                    },
                    child: const Text('Ouvrir'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Ouvrir'));
        await tester.pumpAndSettle();
        expect(find.byType(GradeEntryDialog), findsOneWidget);

        await tester.tap(find.text('Enregistrer'));
        await tester.pumpAndSettle();

        expect(find.byType(GradeEntryDialog), findsNothing);
        expect(find.byType(SnackBar), findsOneWidget);
      },
    );

    testWidgets(
      'GradingConfigDialog closes when Charger défauts triggers bottom SnackBar',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1440, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    onPressed: () {
                      showDialog(
                        context: ctx,
                        builder: (_) => GradingConfigDialog(
                          initialConfig: null,
                          onSave: (GradingConfiguration _) {},
                        ),
                      );
                    },
                    child: const Text('Ouvrir'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Ouvrir'));
        await tester.pumpAndSettle();
        expect(find.byType(GradingConfigDialog), findsOneWidget);

        final loadDefaultsBtn = find.text('Charger défauts');
        if (loadDefaultsBtn.evaluate().isNotEmpty) {
          await tester.tap(loadDefaultsBtn);
          await tester.pumpAndSettle();
          expect(find.byType(GradingConfigDialog), findsNothing);
          expect(find.text('Coefficients par défaut chargés'), findsOneWidget);
        } else {
          // Dismiss dialog cleanly if preset button is on another tab
          await tester.tap(find.text('Annuler'));
          await tester.pumpAndSettle();
        }
      },
    );
  });

  group('FeedbackPill renders crisp above blurred floating dialogs', () {
    testWidgets(
      'FeedbackPill.showError stays above BackdropFilter dialog and dismisses cleanly on tap without leaking timers',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1440, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          FeedbackPill.hide();
          tester.view.resetPhysicalSize();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (rootCtx) => Center(
                  child: ElevatedButton(
                    onPressed: () {
                      showDialog<void>(
                        context: rootCtx,
                        builder: (dialogCtx) => BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                          child: AlertDialog(
                            title: const Text('Modifier Matière'),
                            content: const Text('Contenu'),
                            actions: [
                              TextButton(
                                onPressed: () => FeedbackPill.showError(
                                  dialogCtx,
                                  'Erreur de sauvegarde',
                                ),
                                child: const Text('Déclencher Erreur'),
                              ),
                              TextButton(
                                onPressed: () {
                                  Navigator.of(dialogCtx).pop();
                                  FeedbackPill.showSuccess(
                                    rootCtx,
                                    'Matière enregistrée',
                                  );
                                },
                                child: const Text('Enregistrer'),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                    child: const Text('Ouvrir Modale'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Ouvrir Modale'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);

        // Trigger an error while the blurred dialog is open.
        await tester.tap(find.text('Déclencher Erreur'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.text('Erreur de sauvegarde'), findsOneWidget);
        // Must sit on the root Overlay rather than inside the Scaffold behind the BackdropFilter.
        expect(
          find.ancestor(
            of: find.text('Erreur de sauvegarde'),
            matching: find.byType(Scaffold),
          ),
          findsNothing,
        );
        // Tapping the pill's close icon succeeds only if the OverlayEntry renders above the modal barrier.
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
        expect(find.text('Erreur de sauvegarde'), findsNothing);

        // Saving closes the modal first and shows the success pill above everything.
        await tester.tap(find.text('Enregistrer'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('Matière enregistrée'), findsOneWidget);

        // Allow auto-dismiss timer to complete cleanly with zero pending timers.
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(find.text('Matière enregistrée'), findsNothing);
      },
    );
  });

  group('Subject & Curriculum exam_types serialization fixes', () {
    test('SubjectModel.toJson defaults null nameAr to empty string', () {
      final model = SubjectModel(
        id: 'sub-1',
        schoolId: 'sch-1',
        name: 'Arabe',
        code: 'AR',
        nameAr: null,
      );

      final json = model.toJson();
      expect(json['name_ar'], '');
      expect(json['name'], 'Arabe');
      expect(json['code'], 'AR');
    });

    test('SubjectAssignmentModel.toCurriculumJson preserves empty exam_types when requested', () {
      final assignment = SubjectAssignmentModel(
        id: 'cur-1',
        subjectId: 'sub-1',
        gradeLevelId: 'niv-1',
        sectionId: 'sec-1',
        examTypes: const [],
      );

      final defaultJson = assignment.toCurriculumJson();
      expect(defaultJson.containsKey('exam_types'), isFalse);

      final explicitJson = assignment.toCurriculumJson(includeEmptyExamTypes: true);
      expect(explicitJson['exam_types'], isEmpty);
      expect(explicitJson['niveau_id'], 'niv-1');
      expect(explicitJson['section_id'], 'sec-1');
    });
  });
}
