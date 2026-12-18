import 'package:admin_dashboard/presentation/providers/classes_provider.dart';
import 'package:admin_dashboard/presentation/providers/curriculum_provider.dart';
import 'package:admin_dashboard/presentation/screens/users/user_form_dialog.dart';
import 'package:admin_dashboard/presentation/widgets/modern_time_picker_dialog.dart';
import 'package:admin_dashboard/presentation/widgets/password_reset_dialogs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _EmptyCurriculumNotifier extends CurriculumNotifier {
  @override
  Future<CurriculumState> build() async => CurriculumState();
}

class _EmptyClassesNotifier extends ClassesNotifier {
  @override
  Future<ClassesState> build() async => ClassesState();
}

void main() {
  testWidgets(
      'ModernTimePickerDialog uses blurred backdrop, borderless purple boxes with white text, and returns chosen time',
      (WidgetTester tester) async {
    TimeOfDay? picked;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                picked = await showModernTimePicker(
                  context: context,
                  initialTime: const TimeOfDay(hour: 14, minute: 30),
                );
              },
              child: const Text('Open Picker'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Picker'));
    await tester.pumpAndSettle();

    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.text('Sélectionner une heure'), findsOneWidget);
    expect(find.text('14'), findsOneWidget);
    expect(find.text('30'), findsOneWidget);

    final hourBox = tester.widget<AnimatedContainer>(
      find.ancestor(of: find.text('14'), matching: find.byType(AnimatedContainer)).first,
    );
    final hourDeco = hourBox.decoration! as BoxDecoration;
    expect(hourDeco.color, const Color(0xFF6D4CF6));
    expect(hourDeco.border, isNull);
    expect(hourDeco.borderRadius, BorderRadius.circular(22));
    expect(tester.widget<Text>(find.text('14')).style?.color, Colors.white);

    // Switch to minute mode and confirm white-on-purple styling
    await tester.tap(find.text('30'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<Text>(find.text('30')).style?.color, Colors.white);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(picked, const TimeOfDay(hour: 14, minute: 30));
  });

  testWidgets('UserFormDialog hides Role dropdown when creating a student', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          curriculumProvider.overrideWith(_EmptyCurriculumNotifier.new),
          classesProvider.overrideWith(_EmptyClassesNotifier.new),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: UserFormDialog(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('SCOLARITÉ'), findsOneWidget);
    expect(find.text('Rôle'), findsNothing);
    expect(find.text('Personnel'), findsNothing);
    expect(find.text('Administrateur'), findsNothing);
  });

  testWidgets(
      'Approve password reset dialog omits blue info banner rectangle completely',
      (WidgetTester tester) async {
    bool? approved;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                approved = await showApprovePasswordResetDialog(
                  context,
                  fullName: 'Aziz',
                  email: 'aziz@ecole.tn',
                );
              },
              child: const Text('Open Approve'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Approve'));
    await tester.pumpAndSettle();

    expect(find.text('Approuver la demande'), findsOneWidget);
    expect(
      find.text(
        'Voulez-vous approuver la demande de réinitialisation de Aziz (aziz@ecole.tn) ?',
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.phonelink_lock_rounded), findsNothing);
    expect(
      find.textContaining('L\'étudiant recevra une fenêtre'),
      findsNothing,
    );

    await tester.tap(find.text('Approuver'));
    await tester.pumpAndSettle();

    expect(approved, isTrue);
  });

  testWidgets(
      'Reject password reset dialog uses compact Add User style field and returns trimmed reason',
      (WidgetTester tester) async {
    String? returnedReason;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                returnedReason = await showRejectPasswordResetDialog(context);
              },
              child: const Text('Open Reject'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Reject'));
    await tester.pumpAndSettle();

    expect(find.text('Rejeter la demande'), findsOneWidget);
    expect(find.text('Motif du rejet (optionnel)'), findsOneWidget);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration?.isDense, isTrue);
    expect(
      field.decoration?.contentPadding,
      const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
    );

    await tester.enterText(find.byType(TextField), '  Secrétariat fermé  ');
    await tester.tap(find.text('Rejeter'));
    await tester.pumpAndSettle();

    expect(returnedReason, 'Secrétariat fermé');
  });
}
