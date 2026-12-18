import 'package:admin_dashboard/data/models/user_model.dart';
import 'package:admin_dashboard/data/services/school_branding_service.dart';
import 'package:admin_dashboard/presentation/providers/auth_provider.dart';
import 'package:admin_dashboard/presentation/providers/password_reset_badge_provider.dart';
import 'package:admin_dashboard/presentation/screens/settings/contact_info_screen.dart';
import 'package:admin_dashboard/presentation/widgets/modern_animated_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestAdminAuthNotifier extends AuthNotifier {
  @override
  AdminAuthState build() => AdminAuthState(
        isLoading: false,
        isAuthenticated: true,
        accessVerified: true,
        user: UserModel(
          id: 'admin-1',
          schoolId: 'school-1',
          email: 'admin@talim.tn',
          fullName: 'Directeur Talim',
          role: 'admin',
          phone: '+216 20 000 111',
          isActive: true,
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
      );
}

class _FakeContactInfoNotifier extends ContactInfoNotifier {
  Map<String, dynamic>? savedPayload;

  @override
  Future<Map<String, dynamic>> build() async {
    return {
      '_school_id': 'school-1',
      'phone': '+216 77 111 222',
      'email': 'contact@school1.tn',
      'address': 'Rue Bourguiba',
      'website': 'https://school1.tn',
      'facebook': 'https://facebook.com/school1',
      'instagram': 'https://instagram.com/school1',
      'tiktok': '',
      'maps': 'https://maps.google.com',
      'show_phone': true,
      'show_email': true,
      'show_address': true,
      'show_website': true,
      'show_facebook': true,
      'show_instagram': true,
      'show_tiktok': false,
      'show_maps': true,
      'hours': 'Lun - Sam: 08:00 - 17:00',
      'schedule_badge': 'Ouvert',
      'schedule_description': '',
      'schedule_days': {
        'lun': {'label': 'Lun', 'fullName': 'Lundi', 'open': '08h00', 'close': '17h00', 'isClosed': false},
        'mar': {'label': 'Mar', 'fullName': 'Mardi', 'open': '08h00', 'close': '17h00', 'isClosed': false},
        'mer': {'label': 'Mer', 'fullName': 'Mercredi', 'open': '08h00', 'close': '17h00', 'isClosed': false},
        'jeu': {'label': 'Jeu', 'fullName': 'Jeudi', 'open': '08h00', 'close': '17h00', 'isClosed': false},
        'ven': {'label': 'Ven', 'fullName': 'Vendredi', 'open': '08h00', 'close': '17h00', 'isClosed': false},
        'sam': {'label': 'Sam', 'fullName': 'Samedi', 'open': '08h00', 'close': '17h00', 'isClosed': false},
        'dim': {'label': 'Dim', 'fullName': 'Dimanche', 'open': '08h00', 'close': '17h00', 'isClosed': true},
      },
    };
  }

  @override
  Future<bool> saveContactInfo(Map<String, dynamic> info) async {
    savedPayload = Map<String, dynamic>.from(info);
    state = AsyncValue.data(info);
    return true;
  }
}

void main() {
  testWidgets(
      'ContactInfoScreen exposes ModernAnimatedSwitch visibility toggles for Nos coordonnées and Réseaux Sociaux and persists them',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    late _FakeContactInfoNotifier fakeNotifier;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_TestAdminAuthNotifier.new),
          pendingPasswordResetCountProvider.overrideWith((_) async => 0),
          currentSchoolBrandingProvider.overrideWith((_) async => {
                'id': 'school-1',
                'name': 'École Horizon',
              }),
          contactInfoProvider.overrideWith(() {
            fakeNotifier = _FakeContactInfoNotifier();
            return fakeNotifier;
          }),
        ],
        child: const MaterialApp(
          home: ContactInfoScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('Nos coordonnées (Carte Contact App Mobile)'), findsOneWidget);
    expect(find.text('Réseaux Sociaux & Carte Google Maps (App Mobile)'), findsOneWidget);
    expect(find.text('Badge de statut (ex: Ouvert à tous)'), findsNothing);
    expect(
      find.textContaining('Activez ou désactivez'),
      findsNothing,
    );
    expect(
      find.textContaining('Activez ou masquez'),
      findsNothing,
    );

    final visibleText = tester.widget<Text>(find.text('Visible').first);
    expect(visibleText.style?.color, const Color(0xFF0F172A));

    // Toggle Adresse email switch (find the Row containing 'Adresse email' and its ModernAnimatedSwitch)
    final emailRow = find.ancestor(
      of: find.text('Adresse email'),
      matching: find.byType(Row),
    ).first;
    final emailSwitchFinder = find.descendant(
      of: emailRow,
      matching: find.byType(ModernAnimatedSwitch),
    );
    expect(emailSwitchFinder, findsOneWidget);
    final emailSwitchWidget = tester.widget<ModernAnimatedSwitch>(emailSwitchFinder);
    expect(emailSwitchWidget.activeColor, const Color(0xFF0F172A));
    await tester.tap(emailSwitchFinder);
    await tester.pump(const Duration(milliseconds: 220));

    // Scroll to schedule section and verify Ouvert & clock icons are black (#1E293B)
    await tester.scrollUntilVisible(
      find.text('Créneaux par jour :'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump(const Duration(milliseconds: 100));

    final ouvertText = tester.widget<Text>(find.text('Ouvert').first);
    expect(ouvertText.style?.color, const Color(0xFF1E293B));
    final timeIcon = tester.widget<Icon>(find.byIcon(Icons.access_time_rounded).first);
    expect(timeIcon.color, const Color(0xFF1E293B));

    // Scroll to social section and toggle Lien Facebook off
    await tester.scrollUntilVisible(
      find.text('Lien Facebook'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump(const Duration(milliseconds: 100));

    final fbRow = find.ancestor(
      of: find.text('Lien Facebook'),
      matching: find.byType(Row),
    ).first;
    final fbSwitch = find.descendant(
      of: fbRow,
      matching: find.byType(ModernAnimatedSwitch),
    );
    expect(fbSwitch, findsOneWidget);
    await tester.tap(fbSwitch);
    await tester.pump(const Duration(milliseconds: 220));

    await tester.tap(find.text('Sauvegarder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    expect(fakeNotifier.savedPayload, isNotNull);
    expect(fakeNotifier.savedPayload!['show_phone'], isTrue);
    expect(fakeNotifier.savedPayload!['show_email'], isFalse);
    expect(fakeNotifier.savedPayload!['show_address'], isTrue);
    expect(fakeNotifier.savedPayload!['show_website'], isTrue);
    expect(fakeNotifier.savedPayload!['show_facebook'], isFalse);
    expect(fakeNotifier.savedPayload!['show_instagram'], isTrue);
    expect(fakeNotifier.savedPayload!['show_tiktok'], isFalse);
    expect(fakeNotifier.savedPayload!['show_maps'], isTrue);
    expect(find.text('Informations sauvegardées avec succès!'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
  });
}
