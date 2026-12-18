import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:student_portal/core/l10n/app_localizations.dart';
import 'package:student_portal/core/theme/arabic_typography.dart';
import 'package:student_portal/data/models/enrollment_model.dart';
import 'package:student_portal/data/models/school_model.dart';
import 'package:student_portal/data/models/user_model.dart';
import 'package:student_portal/data/services/offline_cache_service.dart';
import 'package:student_portal/presentation/providers/announcements_provider.dart';
import 'package:student_portal/presentation/providers/auth_provider.dart';
import 'package:student_portal/presentation/providers/suggestions_provider.dart';
import 'package:student_portal/presentation/screens/notifications/notifications_screen.dart';
import 'package:student_portal/presentation/screens/suggestions/suggestions_screen_new.dart';
import 'package:student_portal/presentation/widgets/notifications_screen_skeleton.dart';
import 'package:student_portal/presentation/widgets/suggestions_screen_skeleton.dart';

class _FakeAuthNotifier extends StateNotifier<AuthState> implements AuthNotifier {
  _FakeAuthNotifier(super.state);

  void emit(AuthState next) {
    state = next;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    await OfflineCacheService.instance.init();
  });

  group('ArabicTypography script-aware policy', () {
    test('containsArabic detects Arabic ranges and excludes pure Latin text', () {
      expect(ArabicTypography.containsArabic('المنحة / المساعدة الاجتماعية'), isTrue);
      expect(ArabicTypography.containsArabic('Demande المنحة'), isTrue);
      expect(ArabicTypography.containsArabic('Bourse / Aide sociale 2026'), isFalse);
      expect(ArabicTypography.containsArabic(''), isFalse);
      expect(ArabicTypography.containsArabic(null), isFalse);
    });

    testWidgets('uses Cairo and Tajawal for Arabic strings even when UI locale is French', (tester) async {
      late TextStyle latinBodyStyle;
      late TextStyle arabicBodyStyle;
      late TextStyle arabicSubtitleStyle;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              latinBodyStyle = ArabicTypography.bodyStyle(
                context,
                text: 'Demande de bourse',
              );
              arabicBodyStyle = ArabicTypography.bodyStyle(
                context,
                text: 'أرجو مراجعة ملف المنحة الخاصة بي',
              );
              arabicSubtitleStyle = ArabicTypography.subtitleStyle(
                context,
                text: 'المنحة / المساعدة الاجتماعية',
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pump();

      expect(latinBodyStyle.fontFamily, isNull);
      expect(arabicBodyStyle.fontFamily, contains('Tajawal'));
      expect(arabicSubtitleStyle.fontFamily, contains('Cairo'));
    });
  });

  group('Suggestion card deduplication, Arabic typography & optimistic submission', () {
    test('isDuplicateSuggestionTypeTitle detects EN/FR/AR category labels cleanly', () {
      final l10nFr = AppLocalizations(const Locale('fr'));
      expect(
        l10nFr.isDuplicateSuggestionTypeTitle('المنحة / المساعدة الاجتماعية', 'Bourse'),
        isTrue,
      );
      expect(
        l10nFr.isDuplicateSuggestionTypeTitle('التسجيل / إعادة التسجيل', 'Inscription'),
        isTrue,
      );
      expect(
        l10nFr.isDuplicateSuggestionTypeTitle('Bourse / Aide sociale', 'Bourse'),
        isTrue,
      );
      expect(
        l10nFr.isDuplicateSuggestionTypeTitle('Scholarship / Financial aid', 'Bourse'),
        isTrue,
      );
      expect(
        l10nFr.isDuplicateSuggestionTypeTitle('Suggestions', 'Autre'),
        isTrue,
      );
      expect(
        l10nFr.isDuplicateSuggestionTypeTitle('Demande urgente dossier', 'Bourse'),
        isFalse,
      );
    });

    testWidgets(
      'SuggestionsScreen suppresses duplicate type titles, renders optimistic entries immediately, and keeps Arabic font policy in FR locale',
      (tester) async {
        tester.view.physicalSize = const Size(440, 956);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final optimisticNotifier = OptimisticSuggestionsNotifier('u-1');
        final fetched = [
          Suggestion(
            id: 's-1',
            studentId: 'u-1',
            title: 'المنحة / المساعدة الاجتماعية',
            body: 'أرجو مراجعة ملف المنحة الخاصة بي',
            suggestionType: 'bourse',
            status: 'sent',
            createdAt: DateTime(2026, 12, 16, 20, 51),
          ),
          Suggestion(
            id: 's-2',
            studentId: 'u-1',
            title: 'Objet personnalisé',
            body: 'Bonjour administration',
            suggestionType: 'autre',
            status: 'sent',
            createdAt: DateTime(2026, 12, 15, 10, 0),
          ),
        ];

        optimisticNotifier.add(
          Suggestion(
            id: 'local_999',
            studentId: 'u-1',
            title: 'Bourse / Aide sociale',
            body: 'Suggestion envoyee instantanement',
            suggestionType: 'bourse',
            status: 'sent',
            createdAt: DateTime(2026, 12, 18, 22, 0),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              suggestionsProvider.overrideWith((_) async => fetched),
              optimisticSuggestionsProvider.overrideWith((_) => optimisticNotifier),
              readRepliedSuggestionsProvider.overrideWith(
                (_) => ReadRepliedSuggestionsNotifier('u-1'),
              ),
            ],
            child: const MaterialApp(
              locale: Locale('fr'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(body: SuggestionsScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Duplicate category titles from auto-filled subjects are hidden
        expect(find.text('المنحة / المساعدة الاجتماعية'), findsNothing);
        expect(find.text('Bourse / Aide sociale'), findsNothing);
        // Short accent category label IS rendered
        expect(find.text('Bourse'), findsNWidgets(2));
        // Genuine custom subject IS preserved
        expect(find.text('Objet personnalisé'), findsOneWidget);
        // Optimistic suggestion appears immediately
        expect(find.text('Suggestion envoyee instantanement'), findsOneWidget);

        // Arabic suggestion body in FR locale uses Tajawal font family
        final arabicBodyText = tester.widget<Text>(
          find.text('أرجو مراجعة ملف المنحة الخاصة بي'),
        );
        expect(arabicBodyText.style?.fontFamily, contains('Tajawal'));
      },
    );
  });

  group('AuthState value equality & background reload stability', () {
    test('AuthState and domain models suppress duplicate identical silent emits', () {
      final created = DateTime.utc(2026, 9, 1, 8, 0, 0);
      final updated = DateTime.utc(2026, 9, 10, 12, 0, 0);

      UserModel makeUser() => UserModel(
        id: 'u-1',
        schoolId: 'sch-1',
        role: 'student',
        fullName: 'Sami Ben Ali',
        email: 'sami@example.com',
        createdAt: created,
        updatedAt: updated,
      );

      SchoolModel makeSchool() => SchoolModel(
        id: 'sch-1',
        name: 'Lycee Pilote',
        createdAt: created,
      );

      EnrollmentModel makeEnrollment() => EnrollmentModel(
        id: 'enr-1',
        userId: 'u-1',
        classId: 'cls-1',
        academicYearId: 'yr-1',
        createdAt: created,
        classInfo: ClassModel(
          id: 'cls-1',
          schoolId: 'sch-1',
          name: '1ere A',
          createdAt: created,
        ),
      );

      final s1 = AuthState(
        isLoading: false,
        isAuthenticated: true,
        user: makeUser(),
        school: makeSchool(),
        enrollment: makeEnrollment(),
        accessVerified: true,
        schoolConfigVersion: 2,
      );
      final s2 = AuthState(
        isLoading: false,
        isAuthenticated: true,
        user: makeUser(),
        school: makeSchool(),
        enrollment: makeEnrollment(),
        accessVerified: true,
        schoolConfigVersion: 2,
      );

      expect(s1 == s2, isTrue);
      expect(s1.hashCode, s2.hashCode);

      final fakeAuth = _FakeAuthNotifier(s1);
      final container = ProviderContainer(
        overrides: [authProvider.overrideWith((_) => fakeAuth)],
      );
      addTearDown(container.dispose);

      var downstreamBuilds = 0;
      final downstream = Provider<String>((ref) {
        downstreamBuilds++;
        return ref.watch(authProvider).user?.fullName ?? '';
      });
      expect(container.read(downstream), 'Sami Ben Ali');
      expect(downstreamBuilds, 1);

      // Re-emitting value-equal AuthState should NOT notify downstream listeners
      fakeAuth.emit(s2);
      expect(downstreamBuilds, 1);

      // Changing a real field SHOULD notify
      fakeAuth.emit(s2.copyWith(user: makeUser().copyWith(fullName: 'Sami Updated')));
      expect(container.read(downstream), 'Sami Updated');
      expect(downstreamBuilds, 2);
    });

    testWidgets(
      'SuggestionsScreen and NotificationsScreen keep visible cards instead of flashing skeletons during background reloads',
      (tester) async {
        tester.view.physicalSize = const Size(440, 956);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        Completer<List<StudentAnnouncement>>? reloadCompleter;
        var fetchCount = 0;

        final container = ProviderContainer(
          overrides: [
            authProvider.overrideWith(
              (_) => _FakeAuthNotifier(
                AuthState(
                  isLoading: false,
                  isAuthenticated: true,
                  user: UserModel(
                    id: 'u-1',
                    schoolId: 'sch-1',
                    role: 'student',
                    fullName: 'Test Student',
                    email: 't@example.com',
                    createdAt: DateTime(2026, 1, 1),
                    updatedAt: DateTime(2026, 1, 1),
                  ),
                ),
              ),
            ),
            globalAnnouncementsProvider.overrideWith((_) async {
              fetchCount++;
              if (fetchCount > 1 && reloadCompleter != null) {
                return reloadCompleter.future;
              }
              return [
                StudentAnnouncement(
                  id: 'ann-1',
                  schoolId: 'sch-1',
                  title: 'Annonce Initiale',
                  body: 'Contenu toujours visible pendant le refresh',
                  announcementType: 'general',
                  publishedAt: DateTime(2026, 12, 18, 10, 0),
                  createdAt: DateTime(2026, 12, 18, 10, 0),
                ),
              ];
            }),
            readAnnouncementsProvider.overrideWith(
              (_) => ReadAnnouncementsNotifier('u-1'),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              locale: Locale('fr'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(body: NotificationsScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Annonce Initiale'), findsOneWidget);
        expect(find.byType(NotificationsCardsSkeleton), findsNothing);

        // Trigger a background invalidation that stays in-flight (isReloading = true)
        reloadCompleter = Completer<List<StudentAnnouncement>>();
        container.invalidate(globalAnnouncementsProvider);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Existing card must stay visible with zero skeleton flash while reloading
        expect(find.byType(NotificationsCardsSkeleton), findsNothing);
        expect(find.text('Annonce Initiale'), findsOneWidget);

        // Complete reload silently -> new item replaces cleanly
        reloadCompleter.complete([
          StudentAnnouncement(
            id: 'ann-2',
            schoolId: 'sch-1',
            title: 'Annonce Mise a Jour',
            body: 'Nouvelle annonce silencieuse',
            announcementType: 'general',
            publishedAt: DateTime(2026, 12, 18, 11, 0),
            createdAt: DateTime(2026, 12, 18, 11, 0),
          ),
        ]);
        await tester.pumpAndSettle();

        expect(find.text('Annonce Mise a Jour'), findsOneWidget);
        expect(find.byType(NotificationsCardsSkeleton), findsNothing);
      },
    );

    testWidgets(
      'SuggestionsScreen keeps visible cards when suggestionsProvider reloads in background',
      (tester) async {
        tester.view.physicalSize = const Size(440, 956);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        Completer<List<Suggestion>>? reloadCompleter;
        var fetchCount = 0;

        final container = ProviderContainer(
          overrides: [
            suggestionsProvider.overrideWith((_) async {
              fetchCount++;
              if (fetchCount > 1 && reloadCompleter != null) {
                return reloadCompleter.future;
              }
              return [
                Suggestion(
                  id: 's-init',
                  studentId: 'u-1',
                  title: 'Demande initiale',
                  body: 'Texte visible sans flash',
                  suggestionType: 'autre',
                  status: 'sent',
                  createdAt: DateTime(2026, 12, 18, 9, 0),
                ),
              ];
            }),
            optimisticSuggestionsProvider.overrideWith(
              (_) => OptimisticSuggestionsNotifier('u-1'),
            ),
            readRepliedSuggestionsProvider.overrideWith(
              (_) => ReadRepliedSuggestionsNotifier('u-1'),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              locale: Locale('fr'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(body: SuggestionsScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Texte visible sans flash'), findsOneWidget);
        expect(find.byType(SuggestionsCardsSkeleton), findsNothing);

        reloadCompleter = Completer<List<Suggestion>>();
        container.invalidate(suggestionsProvider);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(SuggestionsCardsSkeleton), findsNothing);
        expect(find.text('Texte visible sans flash'), findsOneWidget);

        reloadCompleter.complete([
          Suggestion(
            id: 's-new',
            studentId: 'u-1',
            title: 'Demande mise a jour',
            body: 'Nouvelle reponse silencieuse',
            suggestionType: 'autre',
            status: 'replied',
            createdAt: DateTime(2026, 12, 18, 12, 0),
          ),
        ]);
        await tester.pumpAndSettle();

        expect(find.text('Nouvelle reponse silencieuse'), findsOneWidget);
        expect(find.byType(SuggestionsCardsSkeleton), findsNothing);
      },
    );
  });
}
