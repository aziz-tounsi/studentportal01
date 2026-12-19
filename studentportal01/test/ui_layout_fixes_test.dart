import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:student_portal/core/l10n/app_localizations.dart';
import 'package:student_portal/data/models/document_model.dart';
import 'package:student_portal/data/models/grade_model.dart';
import 'package:student_portal/data/models/user_model.dart';
import 'package:student_portal/data/services/core_data_service.dart';
import 'package:student_portal/presentation/providers/announcements_provider.dart';
import 'package:student_portal/presentation/providers/auth_provider.dart';
import 'package:student_portal/presentation/providers/avatar_provider.dart';
import 'package:student_portal/presentation/providers/locale_provider.dart';
import 'package:student_portal/presentation/providers/school_provider.dart';
import 'package:student_portal/presentation/providers/student_context_provider.dart';
import 'package:student_portal/presentation/screens/about/about_screen.dart';
import 'package:student_portal/presentation/screens/absences/absence_detail_screen.dart';
import 'package:student_portal/presentation/screens/contact/contact_screen.dart';
import 'package:student_portal/presentation/screens/documents/documents_screen.dart';
import 'package:student_portal/presentation/screens/profile/profile_screen.dart';
import 'package:student_portal/presentation/screens/settings/settings_screen.dart';
import 'package:student_portal/presentation/widgets/about_skeleton.dart';
import 'package:student_portal/presentation/widgets/bouncy_dropdown_selector.dart';
import 'package:student_portal/presentation/widgets/bubble_nav_bar.dart';
import 'package:student_portal/presentation/widgets/contact_skeleton.dart';
import 'package:student_portal/presentation/widgets/glass_card.dart';
import 'package:student_portal/presentation/widgets/ios_edge_swipe_back.dart';
import 'package:student_portal/presentation/widgets/profile_skeleton.dart';
import 'package:student_portal/presentation/widgets/school_logo_widget.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('DocumentsScreen dropdown opens directly below All types button', (tester) async {
    tester.view.physicalSize = const Size(440, 956);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    // Stub document that is visible to any student (no tags, school-wide)
    final stubDoc = DocumentModel(
      id: 'test-1',
      schoolId: 'school-1',
      classId: null,
      title: 'Test Document',
      description: 'A sample document',
      category: 'administrative',
      semester: null,
      fileUrl: 'https://example.com/file.pdf',
      fileName: 'file.pdf',
      fileSize: 1024,
      mimeType: 'application/pdf',
      uploadedBy: null,
      studentId: null,
      studentName: null,
      studentCode: null,
      createdAt: DateTime(2026, 1, 1),
    );

    final stubSemesters = [
      SemesterInfo(
        id: 's1',
        name: 'Semestre 1',
        number: 1,
        isCurrent: true,
        startDate: DateTime(2026, 9, 1),
        endDate: DateTime(2027, 1, 31),
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          allStudentDocumentsProvider.overrideWith((_) async => [stubDoc]),
          semestersProvider.overrideWith((_) async => stubSemesters),
          readDocumentsProvider.overrideWith((ref) => ReadDocumentsNotifier('test_user')),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: IosEdgeSwipeBack(
              onReturn: () {},
              child: const DocumentsScreen(),
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    final selectorFinder = find.byType(BouncyDropdownSelector<String>);
    expect(selectorFinder, findsOneWidget);
    final triggerRect = tester.getRect(selectorFinder);

    await tester.tap(selectorFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final listViewFinder = find.byType(ListView);
    final menuRect = tester.getRect(listViewFinder.last);

    // Dropdown should open cleanly ~6px directly below the trigger (menu ListView has 6px internal top padding)
    expect(menuRect.top - triggerRect.bottom, inInclusiveRange(4.0, 16.0));
    expect((menuRect.right - triggerRect.right).abs(), lessThan(5.0));

    // Close overlay cleanly before teardown
    BouncyDropdownSelector.closeAll();
    await tester.pump();
  });

  testWidgets('BubbleNavBar pill width is trimmed while keeping button centers unchanged', (tester) async {
    tester.view.physicalSize = const Size(440, 956);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          classMessagesCountProvider.overrideWithValue(0),
          globalAnnouncementsCountProvider.overrideWithValue(0),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: BubbleNavBar(currentIndex: 0),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final homeIcon = tester.getCenter(find.byIcon(Icons.home_rounded));
    final mailIcon = tester.getCenter(find.byIcon(Icons.mail_rounded));
    final notifIcon = tester.getCenter(find.byIcon(Icons.notifications_rounded));
    final aiIcon = tester.getCenter(find.byIcon(Icons.auto_awesome));
    final pillRect = tester.getRect(
      find.descendant(
        of: find.byType(BubbleNavBar),
        matching: find.byType(ClipRRect),
      ),
    );

    expect(pillRect.width, lessThan(325.0));
    expect((homeIcon.dx + aiIcon.dx) / 2, closeTo(220.0, 0.5));
    expect((mailIcon.dx + notifIcon.dx) / 2, closeTo(220.0, 0.5));
  });

  testWidgets('GlassCard preserves proportional text scaling across screen sizes despite OS textScaler', (tester) async {
    Future<(double title, double subtitle, TextScaler scaler)> pumpAndMeasure(
        double width, double height, double osTextScale) async {
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(osTextScale)),
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  height: height,
                  child: GlassCard(
                    icon: Icons.lightbulb_rounded,
                    label: 'Suggestions',
                    subtitle: 'Share your ideas',
                    gradientColors: const [Color(0xFF8B5CF6), Color(0xFF6366F1)],
                    badgeCount: 2,
                    onTap: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final titleEl = tester.element(find.text('Suggestions'));
      final titleWidget = titleEl.widget as Text;
      final subtitleWidget = tester.widget<Text>(find.text('Share your ideas'));
      final effectiveScaler = MediaQuery.textScalerOf(titleEl);
      return (titleWidget.style!.fontSize!, subtitleWidget.style!.fontSize!, effectiveScaler);
    }

    // Standard iPhone 16 Pro Max card width (189.0) -> exact 22.0 / 15.5 regardless of OS textScaler
    final res189 = await pumpAndMeasure(189.0, 205.0, 1.35);
    expect(res189.$1, closeTo(22.0, 0.01));
    expect(res189.$2, closeTo(15.5, 0.01));
    expect(res189.$3, TextScaler.noScaling);

    // Emulator 412dp card width (179.0) -> scaled proportionally
    final res179 = await pumpAndMeasure(179.0, 194.6, 1.0);
    expect(res179.$1, closeTo(22.0 * (179.0 / 189.0), 0.01));
    expect(res179.$2, closeTo(15.5 * (179.0 / 189.0), 0.01));

    // Infinix Smart 8 card width (159.0) -> scaled proportionally despite 1.2x OS font scale
    final res159 = await pumpAndMeasure(159.0, 187.1, 1.2);
    expect(res159.$1, closeTo(22.0 * (159.0 / 189.0), 0.01));
    expect(res159.$2, closeTo(15.5 * (159.0 / 189.0), 0.01));
    expect(res159.$3, TextScaler.noScaling);
  });

  testWidgets('GlassCard aligns Arabic title, subtitle, icon, and badge cleanly in RTL', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 179.0,
                height: 194.6,
                child: GlassCard(
                  icon: Icons.lightbulb_rounded,
                  label: 'الاقتراحات',
                  subtitle: 'شارك أفكارك',
                  gradientColors: const [Color(0xFF8B5CF6), Color(0xFF6366F1)],
                  badgeCount: 2,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final cardRect = tester.getRect(find.byType(GlassCard));
    final iconRect = tester.getRect(find.byIcon(Icons.lightbulb_rounded));
    final titleRect = tester.getRect(find.text('الاقتراحات'));
    final subtitleRect = tester.getRect(find.text('شارك أفكارك'));
    final badgeRect = tester.getRect(find.text('2'));

    // Icon must sit in top-right (RTL start)
    expect(iconRect.center.dx, greaterThan(cardRect.center.dx));
    // Badge must sit in top-left (RTL end), opposite the icon
    expect(badgeRect.center.dx, lessThan(cardRect.center.dx));
    // Title and subtitle must both align on the right edge (within inner padding)
    expect(cardRect.right - titleRect.right, lessThan(22.0));
    expect((titleRect.right - subtitleRect.right).abs(), lessThan(4.0));
    // Subtitle sits cleanly below title without overlapping
    expect(subtitleRect.top, greaterThan(titleRect.bottom));
  });

  testWidgets('ProfileScreen makes phone number copiable and shows localized toast', (tester) async {
    SharedPreferences.setMockInitialValues({});
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall methodCall) async {
        if (methodCall.method == 'Clipboard.setData') {
          copiedText = (methodCall.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    final testUser = UserModel(
      id: 'stu-1',
      schoolId: 'school-1',
      role: 'student',
      fullName: 'Amira Ben Ali',
      email: 'amira@example.com',
      phone: '+216 22 333 444',
      studentCode: 'STD-001',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith((_) => _TestAuthNotifier(AuthState(
            isAuthenticated: true,
            accessVerified: true,
            user: testUser,
          ))),
          avatarProvider.overrideWith((_) => _TestAvatarNotifier()),
          schoolProvider.overrideWith((_) async => null),
          studentContextProvider.overrideWith((_) async => null),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: ProfileScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('STD-001'), findsNWidgets(2));
    expect(find.text('amira@example.com'), findsOneWidget);

    final phoneText = find.text('\u200E+216 22 333 444');
    expect(phoneText, findsOneWidget);
    final phoneCopyBadge = find.byWidgetPredicate(
      (w) => w is Icon && w.icon == Icons.copy_rounded && w.color == const Color(0xFFF59E0B),
    );
    expect(phoneCopyBadge, findsOneWidget);

    await tester.tap(phoneCopyBadge);
    await tester.pump();
    expect(copiedText, '+216 22 333 444');
    expect(find.text('Phone number copied to clipboard!'), findsOneWidget);
  });

  testWidgets('SettingsScreen hides Notifications & Alerts card while preserving core sections', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localeProvider.overrideWith((_) => _TestLocaleNotifier()),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Notifications & Alerts'), findsNothing);
    expect(find.text('Grades & Evaluations'), findsNothing);
    expect(find.text('Timetable & Courses'), findsNothing);
    expect(find.text('Absences & Late'), findsNothing);
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('Security & Access'), findsOneWidget);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();

    expect(find.text('Privacy Policy'), findsNothing);
    expect(find.text('Account & Data Deletion'), findsNothing);
    expect(find.text('Contact Us'), findsOneWidget);
    expect(find.text('v1.2.1'), findsOneWidget);

    final versionContainer = tester.widget<Container>(
      find.ancestor(of: find.text('v1.2.1'), matching: find.byType(Container)).first,
    );
    final versionDeco = versionContainer.decoration! as BoxDecoration;
    expect(versionDeco.border, isNull);
    expect(versionDeco.borderRadius, BorderRadius.circular(999));
  });

  testWidgets('AboutScreen exposes clickable Vercel legal links including Privacy Policy', (tester) async {
    final launchedUrls = <String>[];
    const urlChannel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(urlChannel, (call) async {
      final url = call.arguments?['url']?.toString();
      if (url != null) launchedUrls.add(url);
      if (call.method == 'canLaunch') return true;
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(urlChannel, null));

    expect(
      AboutScreen.buildLegalUrl('/privacy', 'en'),
      'https://talim-legal.vercel.app/privacy?lang=en',
    );
    expect(
      AboutScreen.buildLegalUrl('/privacy', 'fr'),
      'https://talim-legal.vercel.app/privacy?lang=fr',
    );
    expect(
      AboutScreen.buildLegalUrl('/terms', 'ar'),
      'https://talim-legal.vercel.app/terms?lang=ar',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith((_) => _TestAuthNotifier(AuthState())),
          schoolProvider.overrideWith((_) async => null),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const AboutScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await tester.pumpAndSettle();

    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(find.text('Terms of Use'), findsOneWidget);
    expect(find.text('Account & Data Deletion'), findsOneWidget);

    await tester.tap(find.text('Privacy Policy'));
    await tester.pumpAndSettle();
    expect(
      launchedUrls,
      contains('https://talim-legal.vercel.app/privacy?lang=en'),
    );
  });

  testWidgets('SchoolLogoWidget avoids flashing app_logo while school is loading', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SchoolLogoWidget(
            logoUrl: null,
            size: 80,
            isLoading: true,
          ),
        ),
      ),
    );

    final fallbackImages = find.byWidgetPredicate(
      (w) =>
          w is Image &&
          w.image is AssetImage &&
          (w.image as AssetImage).assetName == SchoolLogoWidget.defaultLogoAsset,
    );
    expect(fallbackImages, findsNothing);
  });

  testWidgets('ContactScreen honors per-field visibility toggles and enlarges Instagram icon', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith((_) => _TestAuthNotifier(AuthState())),
          contactInfoProvider.overrideWith(
            (_) async => <String, dynamic>{
              'phone': '+216 77 123 456',
              'email': 'contact@ecole.tn',
              'website': 'https://ecole.tn',
              'address': 'Avenue Habib Bourguiba',
              'facebook': 'https://facebook.com/ecole',
              'instagram': 'https://instagram.com/ecole',
              'tiktok': 'https://tiktok.com/@ecole',
              'maps': 'https://maps.google.com',
              'show_phone': true,
              'show_email': false,
              'show_website': true,
              'show_address': false,
              'show_facebook': false,
              'show_instagram': true,
              'show_tiktok': false,
              'show_maps': false,
              'hours': 'Lun - Sam: 08:00 - 17:00',
              'schedule_badge': 'Ouvert',
              'schedule_days': const <String, dynamic>{},
            },
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ContactScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('\u200E+216 77 123 456'), findsOneWidget);
    expect(find.text('ecole.tn'), findsOneWidget);
    expect(find.text('contact@ecole.tn'), findsNothing);
    expect(find.text('Avenue Habib Bourguiba'), findsNothing);

    expect(find.text('Instagram'), findsOneWidget);
    expect(find.text('Facebook'), findsNothing);
    expect(find.text('TikTok'), findsNothing);

    final instaImage = tester.widget<Image>(
      find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is AssetImage &&
            (w.image as AssetImage).assetName == 'assets/icons/insta.png',
      ),
    );
    expect(instaImage.width, 50);
    expect(instaImage.height, 50);
  });

  testWidgets('ContactScreen renders equalized social icons, subtitle, RTL header, and wide Arabic days', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith((_) => _TestAuthNotifier(AuthState())),
          contactInfoProvider.overrideWith(
            (_) async => <String, dynamic>{
              'phone': '+216 77 123 456',
              'email': 'contact@ecole.tn',
              'website': 'https://ecole.tn',
              'address': 'Avenue Habib Bourguiba',
              'facebook': 'https://facebook.com/ecole',
              'instagram': 'https://instagram.com/ecole',
              'tiktok': 'https://tiktok.com/@ecole',
              'maps': '',
              'show_phone': true,
              'show_email': true,
              'show_website': false,
              'show_address': false,
              'show_facebook': true,
              'show_instagram': true,
              'show_tiktok': true,
              'show_maps': false,
              'hours': '08:00 - 17:00',
              'schedule_badge': 'Ouvert',
              'schedule_days': const <String, dynamic>{
                'mer': {'open': '08h00', 'close': '17h00', 'isClosed': false},
              },
            },
          ),
        ],
        child: MaterialApp(
          locale: const Locale('ar'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ContactScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('تواصل مع مؤسستك بسهولة'), findsOneWidget);

    final titleFittedBox = tester.widget<FittedBox>(
      find.ancestor(of: find.text('اتصل بنا'), matching: find.byType(FittedBox)).first,
    );
    expect(titleFittedBox.alignment, AlignmentDirectional.centerStart);

    final wedText = tester.widget<Text>(find.text('الأربعاء'));
    expect(wedText.softWrap, isFalse);
    final wedContainer = tester.widget<SizedBox>(
      find.ancestor(of: find.text('الأربعاء'), matching: find.byType(SizedBox)).first,
    );
    expect(wedContainer.width, 88);

    final fbIcon = tester.widget<Icon>(
      find.byWidgetPredicate((w) => w is Icon && w.icon == Icons.facebook),
    );
    expect(fbIcon.size, 38);

    final instaImg = tester.widget<Image>(
      find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is AssetImage &&
            (w.image as AssetImage).assetName == 'assets/icons/insta.png',
      ),
    );
    expect(instaImg.width, 50);
    expect(instaImg.height, 50);

    final tiktokImg = tester.widget<Image>(
      find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is AssetImage &&
            (w.image as AssetImage).assetName == 'assets/icons/tiktok.png',
      ),
    );
    expect(tiktokImg.width, 32);
    expect(tiktokImg.height, 32);
  });

  testWidgets('AboutScreen does not flash app_logo.png while authProvider is loading', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith((_) => _TestAuthNotifier(AuthState(isLoading: true))),
          schoolProvider.overrideWith((_) async => null),
        ],
        child: MaterialApp(
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const AboutScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    final fallbackImages = find.byWidgetPredicate(
      (w) =>
          w is Image &&
          w.image is AssetImage &&
          (w.image as AssetImage).assetName == SchoolLogoWidget.defaultLogoAsset,
    );
    expect(fallbackImages, findsNothing);
  });

  testWidgets('ContactScreen keeps light background without old dark gradient while skeleton loading', (tester) async {
    final pendingCompleter = Completer<Map<String, dynamic>>();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith((_) => _TestAuthNotifier(AuthState())),
          contactInfoProvider.overrideWith((_) => pendingCompleter.future),
        ],
        child: MaterialApp(
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ContactScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(ContactSkeleton), findsOneWidget);

    final gradients = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.gradient)
        .whereType<LinearGradient>()
        .toList();

    expect(
      gradients.any((g) => g.colors.contains(const Color(0xFFF8F0FC))),
      isTrue,
    );
    expect(
      gradients.any(
        (g) =>
            g.colors.contains(const Color(0xFFE8D5F2)) ||
            g.colors.contains(const Color(0xFFD4C4E8)) ||
            g.colors.contains(const Color(0xFFC9D6F0)),
      ),
      isFalse,
    );
  });

  testWidgets('AboutSkeleton and ProfileSkeleton use bright pastel background without dark lavender gradient', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AboutSkeleton(),
      ),
    );
    await tester.pump();

    var gradients = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.gradient)
        .whereType<LinearGradient>()
        .toList();
    expect(gradients.any((g) => g.colors.contains(const Color(0xFFF8F0FC))), isTrue);
    expect(gradients.any((g) => g.colors.contains(const Color(0xFFE8D5F2))), isFalse);

    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ProfileSkeleton(),
      ),
    );
    await tester.pump();

    gradients = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.gradient)
        .whereType<LinearGradient>()
        .toList();
    expect(gradients.any((g) => g.colors.contains(const Color(0xFFF8F0FC))), isTrue);
    expect(gradients.any((g) => g.colors.contains(const Color(0xFFE8D5F2))), isFalse);
  });

  test('ComponentGrade and AbsenceDetailData preserve Arabic exam and subject names', () {
    final comp = ComponentGrade(
      componentId: 'c1',
      componentName: 'ORALE',
      componentNameAr: 'الشفوي والمطالعة',
      componentNameEn: 'Oral',
      weightPercent: 20,
      status: 'ND',
    );
    expect(comp.localizedComponentName('ar'), 'الشفوي والمطالعة');
    expect(comp.localizedComponentName('fr'), 'ORALE');
    expect(comp.localizedComponentName('en'), 'Oral');

    final detail = AbsenceDetailData(
      subjectName: 'Sciences de la Vie et de la Terre',
      subjectNameAr: 'علوم الحياة والأرض',
      subjectNameEn: 'Life & Earth Sciences',
      subjectCode: 'SVT',
      coefficient: 3,
      totalHours: 42,
      weeklyCiHours: 2,
      weeklyTpHours: 1,
      weeks: 14,
      records: const [],
      scheduledDays: const ['monday'],
    );
    expect(detail.localizedSubjectName('ar'), 'علوم الحياة والأرض');
    expect(detail.localizedSubjectName('en'), 'Life & Earth Sciences');
    expect(detail.localizedSubjectName('fr'), 'Sciences de la Vie et de la Terre');
  });
}

class _TestAuthNotifier extends StateNotifier<AuthState> implements AuthNotifier {
  _TestAuthNotifier(super.state);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _TestAvatarNotifier extends StateNotifier<AvatarState> implements AvatarNotifier {
  _TestAvatarNotifier() : super(const AvatarState());
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _TestLocaleNotifier extends StateNotifier<Locale> implements LocaleNotifier {
  _TestLocaleNotifier() : super(const Locale('en'));
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
