import 'package:admin_dashboard/data/models/user_model.dart';
import 'package:admin_dashboard/data/services/school_branding_service.dart';
import 'package:admin_dashboard/presentation/providers/announcements_provider.dart';
import 'package:admin_dashboard/presentation/providers/auth_provider.dart';
import 'package:admin_dashboard/presentation/providers/password_reset_badge_provider.dart';
import 'package:admin_dashboard/presentation/screens/announcements/announcements_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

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

class _FakeAnnouncementsNotifier extends AnnouncementsNotifier {
  final AnnouncementsState _seed;
  _FakeAnnouncementsNotifier(this._seed);

  @override
  Future<AnnouncementsState> build() async => _seed;

  @override
  Future<List<Map<String, dynamic>>> fetchClasses() async => const [];
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
  });

  group('Admin Announcements List Treats Pinned Items Normally', () {
    test(
      'AnnouncementsState.sortAnnouncements does not elevate pinned items over newer normal announcements',
      () {
        final olderPinned = AnnouncementModel(
          id: 'a-old-pinned',
          title: 'Ancienne annonce épinglée',
          content: 'Contenu ancien',
          isPinned: true,
          scope: 'global',
          createdAt: DateTime(2026, 12, 1, 9, 0),
        );
        final newerNormal = AnnouncementModel(
          id: 'b-new-normal',
          title: 'Nouvelle annonce normale',
          content: 'Contenu récent',
          isPinned: false,
          scope: 'global',
          createdAt: DateTime(2026, 12, 17, 10, 0),
        );
        final midNormal = AnnouncementModel(
          id: 'c-mid-normal',
          title: 'Annonce intermédiaire',
          content: 'Contenu moyen',
          isPinned: false,
          scope: 'class',
          createdAt: DateTime(2026, 12, 10, 14, 0),
        );

        final list = [olderPinned, newerNormal, midNormal];
        AnnouncementsState.sortAnnouncements(list, 'date_desc');

        expect(
          list.map((a) => a.id).toList(),
          ['b-new-normal', 'c-mid-normal', 'a-old-pinned'],
        );

        AnnouncementsState.sortAnnouncements(list, 'date_asc');
        expect(
          list.map((a) => a.id).toList(),
          ['a-old-pinned', 'c-mid-normal', 'b-new-normal'],
        );
      },
    );

    testWidgets(
      'AnnouncementsScreen Toutes and Notifications tabs render newer normal announcement above older pinned announcement',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1440, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final seed = AnnouncementsState(
          announcements: [
            AnnouncementModel(
              id: 'pin-1',
              title: 'ZZZ Annonce Épinglée Ancienne',
              content: 'Texte épinglé',
              isPinned: true,
              scope: 'global',
              createdAt: DateTime(2026, 11, 1, 8, 0),
            ),
            AnnouncementModel(
              id: 'norm-1',
              title: 'AAA Annonce Normale Récente',
              content: 'Texte normal récent',
              isPinned: false,
              scope: 'global',
              createdAt: DateTime(2026, 12, 17, 9, 0),
            ),
            AnnouncementModel(
              id: 'class-pin',
              title: 'Annonce Classe Épinglée Ancienne',
              content: 'Texte classe épinglé',
              isPinned: true,
              scope: 'class',
              createdAt: DateTime(2026, 11, 5, 8, 0),
            ),
            AnnouncementModel(
              id: 'class-norm',
              title: 'Annonce Classe Normale Récente',
              content: 'Texte classe normal',
              isPinned: false,
              scope: 'class',
              createdAt: DateTime(2026, 12, 16, 12, 0),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(() => _FakeAuthNotifier()),
              announcementsProvider.overrideWith(
                () => _FakeAnnouncementsNotifier(seed),
              ),
              pendingPasswordResetCountProvider.overrideWith((_) async => 0),
              currentSchoolBrandingProvider.overrideWith(
                (_) async => {'id': 'school-1', 'name': 'École Horizon'},
              ),
            ],
            child: const MaterialApp(home: AnnouncementsScreen()),
          ),
        );

        await tester.pumpAndSettle();

        // In "Toutes", newer normal announcement appears ABOVE older pinned announcement
        final recentPos =
            tester.getTopLeft(find.text('AAA Annonce Normale Récente')).dy;
        final pinnedPos =
            tester.getTopLeft(find.text('ZZZ Annonce Épinglée Ancienne')).dy;
        expect(recentPos, lessThan(pinnedPos));

        // Switch to Notifications tab -> same normal chronological order
        await tester.tap(find.text('Notifications'));
        await tester.pumpAndSettle();
        final notifRecentPos =
            tester.getTopLeft(find.text('AAA Annonce Normale Récente')).dy;
        final notifPinnedPos =
            tester.getTopLeft(find.text('ZZZ Annonce Épinglée Ancienne')).dy;
        expect(notifRecentPos, lessThan(notifPinnedPos));

        // Switch to Messages tab -> same normal chronological order
        await tester.tap(find.text('Messages'));
        await tester.pumpAndSettle();
        final msgRecentPos =
            tester.getTopLeft(find.text('Annonce Classe Normale Récente')).dy;
        final msgPinnedPos =
            tester.getTopLeft(find.text('Annonce Classe Épinglée Ancienne')).dy;
        expect(msgRecentPos, lessThan(msgPinnedPos));
      },
    );
  });

  group('AnnouncementModel.fromJson Class & Student Scope Parsing', () {
    test('extracts className from nested classes map and detects student scope', () {
      final studentRow = AnnouncementModel.fromJson({
        'id': 'stu-1',
        'title': '',
        'body': '**@aziz** Un avertissement vous a été adressé',
        'scope': 'class',
        'class_id': 'cls-4',
        'classes': {'name': '4eme-Lynne'},
        'announcement_type': 'avertissement',
        'payload': {
          'target_student_id': 'stu-uid-1',
          'scope': 'student',
        },
        'created_at': '2026-12-18T19:24:08.000Z',
      });

      expect(studentRow.scope, 'student');
      expect(studentRow.className, '4eme-Lynne');
      expect(studentRow.targetClassId, 'cls-4');
      expect(studentRow.payload['target_student_id'], 'stu-uid-1');
    });

    test('parses string JSON payload and explicit class_name for class scope', () {
      final classRow = AnnouncementModel.fromJson({
        'id': 'cls-ann-1',
        'title': 'Ratrapage',
        'body': 'Cours de rattrapage demain',
        'scope': 'class',
        'class_id': 'cls-6',
        'class_name': '6eme-Tafawek',
        'classes': {'name': 'IgnoredFallback'},
        'payload': '{"reason":"exam"}',
        'published_at': '2026-12-17T12:22:34.000Z',
      });

      expect(classRow.scope, 'class');
      expect(classRow.className, '6eme-Tafawek');
      expect(classRow.payload['reason'], 'exam');
      expect(classRow.title, 'Ratrapage');
    });
  });
}
