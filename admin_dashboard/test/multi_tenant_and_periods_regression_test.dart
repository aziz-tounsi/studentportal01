import 'package:admin_dashboard/data/models/user_model.dart';
import 'package:admin_dashboard/data/services/school_branding_service.dart';
import 'package:admin_dashboard/presentation/providers/auth_provider.dart';
import 'package:admin_dashboard/presentation/providers/password_reset_badge_provider.dart';
import 'package:admin_dashboard/presentation/providers/semesters_provider.dart';
import 'package:admin_dashboard/presentation/screens/semesters/semesters_screen.dart';
import 'package:admin_dashboard/presentation/screens/timetables/timetables_screen.dart';
import 'package:admin_dashboard/presentation/widgets/startup_pill_loader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

class _SwitchableAuthNotifier extends AuthNotifier {
  final AdminAuthState _initial;
  _SwitchableAuthNotifier(this._initial);

  @override
  AdminAuthState build() => _initial;

  void setTenant({
    required String userId,
    required String schoolId,
    int? epochOverride,
  }) {
    state = state.copyWith(
      isLoading: false,
      isAuthenticated: true,
      accessVerified: true,
      isLoggingOut: false,
      dataEpoch: epochOverride ?? (state.dataEpoch + 1),
      user: UserModel(
        id: userId,
        schoolId: schoolId,
        email: '$userId@$schoolId.tn',
        fullName: 'Admin $schoolId',
        role: 'admin',
        isActive: true,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      ),
    );
  }

  void simulateLogout() {
    state = AdminAuthState(
      isAuthenticated: false,
      accessVerified: true,
      isLoggingOut: false,
      dataEpoch: state.dataEpoch + 1,
    );
  }
}

class _FakeSemestersNotifier extends SemestersNotifier {
  final SemestersState _seedState;
  _FakeSemestersNotifier(this._seedState);

  @override
  Future<SemestersState> build() async => _seedState;
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR', null);
  });

  group('Multi-tenant authTenantProvider & timetables state isolation', () {
    test('selectedClassProvider resets when school changes or dataEpoch bumps', () {
      final authNotifier = _SwitchableAuthNotifier(
        AdminAuthState(
          isLoading: false,
          isAuthenticated: true,
          accessVerified: true,
          user: UserModel(
            id: 'admin-a',
            schoolId: 'school-a',
            email: 'a@school-a.tn',
            fullName: 'Admin A',
            role: 'admin',
            isActive: true,
            createdAt: DateTime(2026, 1, 1),
            updatedAt: DateTime(2026, 1, 1),
          ),
        ),
      );

      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(() => authNotifier),
        ],
      );
      addTearDown(container.dispose);

      container.read(selectedClassProvider.notifier).state = ClassInfo(
        id: 'class-a1',
        name: '1P-A',
      );
      expect(container.read(selectedClassProvider)?.id, 'class-a1');
      expect(container.read(authTenantProvider).schoolId, 'school-a');

      // Same school, bumped epoch -> cached selection must clear cleanly.
      authNotifier.bumpDataEpoch();
      expect(container.read(authTenantProvider).dataEpoch, 1);
      expect(container.read(selectedClassProvider), isNull);

      // Re-select class, then sign out -> clears tenant key and selection.
      container.read(selectedClassProvider.notifier).state = ClassInfo(
        id: 'class-a2',
        name: '2P-A',
      );
      authNotifier.simulateLogout();
      final signedOutTenant = container.read(authTenantProvider);
      expect(signedOutTenant.isAuthenticated, isFalse);
      expect(signedOutTenant.schoolId, isNull);
      expect(signedOutTenant.userId, isNull);
      expect(container.read(selectedClassProvider), isNull);

      // Sign in as School B -> tenant key binds to school-b cleanly.
      authNotifier.setTenant(userId: 'admin-b', schoolId: 'school-b');
      final schoolBTenant = container.read(authTenantProvider);
      expect(schoolBTenant.isAuthenticated, isTrue);
      expect(schoolBTenant.schoolId, 'school-b');
      expect(container.read(selectedClassProvider), isNull);
    });

    test('SubjectOfferingInfo matches by subjectId when replacing slot material', () {
      final curriculumItem = SubjectOfferingInfo(
        id: '',
        subjectId: 'subj-math',
        subjectName: 'Mathématiques',
        subjectCode: 'MATH',
      );
      final persistedOffering = SubjectOfferingInfo(
        id: 'off-123',
        subjectId: 'subj-math',
        subjectName: 'Mathématiques',
        subjectCode: 'MATH',
      );
      final otherOffering = SubjectOfferingInfo(
        id: 'off-456',
        subjectId: 'subj-phys',
        subjectName: 'Physique',
        subjectCode: 'PHYS',
      );

      expect(curriculumItem == persistedOffering, isTrue);
      expect(curriculumItem.hashCode, persistedOffering.hashCode);
      expect(persistedOffering == otherOffering, isFalse);
    });
  });

  group('Logout splash overlay', () {
    testWidgets(
      'AdminStartupGuardScreen shows white Talim loader and logout message',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: AdminStartupGuardScreen(
              message: 'Enregistrement et déconnexion...',
            ),
          ),
        );
        await tester.pump();

        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
        expect(scaffold.backgroundColor, Colors.white);
        expect(find.text('Talim'), findsOneWidget);
        expect(find.text('Enregistrement et déconnexion...'), findsOneWidget);
        expect(find.byType(StartupPillLoader), findsOneWidget);
      },
    );
  });

  group('Semesters coverage & special period date overlap helpers', () {
    test('isCurrentYearFullyCovered detects full year span and scopes by academic year', () {
      final year1 = AcademicYearModel(
        id: 'y1',
        name: '2026-2027',
        startDate: DateTime(2026, 9, 15),
        endDate: DateTime(2027, 6, 30),
        isCurrent: true,
      );
      final partialState = SemestersState(
        academicYears: [year1],
        selectedAcademicYearId: 'y1',
        semesters: [
          SemesterModel(
            id: 's1',
            name: 'Trimestre 1',
            number: 1,
            startDate: DateTime(2026, 9, 15),
            endDate: DateTime(2026, 12, 20),
            academicYearId: 'y1',
          ),
        ],
      );
      expect(partialState.isCurrentYearFullyCovered, isFalse);

      final coveredState = SemestersState(
        academicYears: [year1],
        selectedAcademicYearId: 'y1',
        semesters: [
          ...partialState.semesters,
          SemesterModel(
            id: 's2',
            name: 'Trimestre 2',
            number: 2,
            startDate: DateTime(2026, 12, 21),
            endDate: DateTime(2027, 6, 30),
            academicYearId: 'y1',
          ),
        ],
        vacationPeriods: [
          VacationPeriodModel(
            id: 'v1',
            schoolId: 'school-1',
            academicYearId: 'y1',
            name: 'Vacances hiver',
            startDate: DateTime(2026, 12, 21),
            endDate: DateTime(2027, 1, 3),
            type: 'manual',
          ),
          VacationPeriodModel(
            id: 'v2',
            schoolId: 'school-1',
            academicYearId: 'y2',
            name: 'Autre année',
            startDate: DateTime(2027, 12, 20),
            endDate: DateTime(2027, 12, 31),
            type: 'manual',
          ),
        ],
        examPeriods: [
          ExamPeriodModel(
            id: 'e1',
            schoolId: 'school-1',
            academicYearId: 'y1',
            name: 'DS T1',
            startDate: DateTime(2026, 12, 1),
            endDate: DateTime(2026, 12, 10),
          ),
        ],
      );
      expect(coveredState.isCurrentYearFullyCovered, isTrue);
      expect(coveredState.filteredVacations('y1').map((v) => v.id), ['v1']);
      expect(coveredState.filteredExams('y1').map((e) => e.id), ['e1']);
      expect(coveredState.filteredExams('y2'), isEmpty);
    });

    test('specialPeriodOverlapsRange handles boundary inclusive and date-only comparisons', () {
      final semStart = DateTime(2026, 9, 15, 0, 0);
      final semEnd = DateTime(2026, 12, 20, 0, 0);

      expect(
        specialPeriodOverlapsRange(
          DateTime(2026, 12, 20, 23, 0),
          DateTime(2026, 12, 20, 23, 30),
          semStart,
          semEnd,
        ),
        isTrue,
      );

      expect(
        specialPeriodOverlapsRange(
          DateTime(2026, 12, 21),
          DateTime(2026, 12, 31),
          semStart,
          semEnd,
        ),
        isFalse,
      );
    });

    testWidgets(
      'SemestersScreen opens Examens & Vacances when full year covered and filters partition specials on edit',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final year = AcademicYearModel(
          id: 'y1',
          name: '2026-2027',
          startDate: DateTime(2026, 9, 15),
          endDate: DateTime(2027, 6, 30),
          isCurrent: true,
        );
        final sem1 = SemesterModel(
          id: 's1',
          name: 'Semestre 1',
          number: 1,
          startDate: DateTime(2026, 9, 15),
          endDate: DateTime(2027, 1, 31),
          academicYearId: 'y1',
          isCurrent: true,
        );
        final sem2 = SemesterModel(
          id: 's2',
          name: 'Semestre 2',
          number: 2,
          startDate: DateTime(2027, 2, 1),
          endDate: DateTime(2027, 6, 30),
          academicYearId: 'y1',
        );
        final seed = SemestersState(
          academicYears: [year],
          selectedAcademicYearId: 'y1',
          semesters: [sem1, sem2],
          vacationPeriods: [
            VacationPeriodModel(
              id: 'v1',
              schoolId: 'school-1',
              academicYearId: 'y1',
              name: 'Congé Hiver T1',
              startDate: DateTime(2026, 12, 21),
              endDate: DateTime(2027, 1, 3),
              type: 'manual',
            ),
            VacationPeriodModel(
              id: 'v2',
              schoolId: 'school-1',
              academicYearId: 'y1',
              name: 'Congé Printemps T2',
              startDate: DateTime(2027, 3, 20),
              endDate: DateTime(2027, 4, 2),
              type: 'manual',
            ),
          ],
          examPeriods: [
            ExamPeriodModel(
              id: 'e1',
              schoolId: 'school-1',
              academicYearId: 'y1',
              name: 'Synthèse S1',
              startDate: DateTime(2027, 1, 10),
              endDate: DateTime(2027, 1, 20),
            ),
            ExamPeriodModel(
              id: 'e2',
              schoolId: 'school-1',
              academicYearId: 'y1',
              name: 'Synthèse S2',
              startDate: DateTime(2027, 5, 20),
              endDate: DateTime(2027, 5, 30),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(
                () => _SwitchableAuthNotifier(
                  AdminAuthState(
                    isLoading: false,
                    isAuthenticated: true,
                    accessVerified: true,
                    user: UserModel(
                      id: 'admin-1',
                      schoolId: 'school-1',
                      email: 'admin@talim.tn',
                      fullName: 'Directeur',
                      role: 'admin',
                      isActive: true,
                      createdAt: DateTime(2026, 1, 1),
                      updatedAt: DateTime(2026, 1, 1),
                    ),
                  ),
                ),
              ),
              pendingPasswordResetCountProvider.overrideWith((_) async => 0),
              currentSchoolBrandingProvider.overrideWith((_) async => {
                    'id': 'school-1',
                    'name': 'École Talim',
                  }),
              semestersProvider.overrideWith(() => _FakeSemestersNotifier(seed)),
            ],
            child: const MaterialApp(
              home: SemestersScreen(),
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(find.text('Périodes académiques'), findsOneWidget);

        // Clicking Ajouter while year is fully covered opens Examens & Vacances.
        await tester.tap(find.text('Ajouter'));
        await tester.pumpAndSettle();
        expect(find.text('Examens & Vacances'), findsOneWidget);

        // Close Examens & Vacances and open first semester Modifier modal.
        await tester.tap(find.text('Annuler').first);
        await tester.pumpAndSettle();

        final semestre1Card = find
            .ancestor(
              of: find.text('Semestre 1'),
              matching: find.byType(Container),
            )
            .last;
        final editButton = find.descendant(
          of: semestre1Card,
          matching: find.byIcon(Icons.edit),
        );
        await tester.ensureVisible(editButton);
        await tester.tap(editButton);
        await tester.pumpAndSettle();

        // Only S1 special periods should appear inside Semestre 1 edit modal.
        final modalFinder = find.byType(Dialog);
        expect(modalFinder, findsOneWidget);
        expect(
          find.descendant(
            of: modalFinder,
            matching: find.text('Vacances supplémentaires'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: modalFinder,
            matching: find.text('Périodes d\'examens'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: modalFinder, matching: find.text('21 décembre 2026')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: modalFinder, matching: find.text('10 janvier 2027')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: modalFinder, matching: find.text('20 mars 2027')),
          findsNothing,
        );
        expect(
          find.descendant(of: modalFinder, matching: find.text('20 mai 2027')),
          findsNothing,
        );
      },
    );
  });
}

