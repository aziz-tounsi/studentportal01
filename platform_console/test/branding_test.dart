import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:platform_console/core/localization/console_translations.dart';
import 'package:platform_console/presentation/providers/console_auth_provider.dart';
import 'package:platform_console/presentation/providers/platform_provider.dart';
import 'package:platform_console/presentation/screens/login_screen.dart';
import 'package:platform_console/presentation/widgets/console_sidebar.dart';

class _TestPlatformNotifier extends PlatformNotifier {
  @override
  PlatformState build() => PlatformState(isLoading: false);
}

class _LoadingConsoleAuthNotifier extends ConsoleAuthNotifier {
  @override
  ConsoleAuthState build() => ConsoleAuthState(
        isInitialized: false,
        isLoading: true,
        isAuthenticated: false,
      );
}

class _UnauthConsoleAuthNotifier extends ConsoleAuthNotifier {
  @override
  ConsoleAuthState build() => ConsoleAuthState(
        isInitialized: true,
        isLoading: false,
        isAuthenticated: false,
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Taalim Console Dashboard branding', () {
    test('Translations use Taalim Console Dashboard branding in EN and FR', () {
      expect(ConsoleStringsEn().loginTitle, 'Taalim Console Dashboard');
      expect(ConsoleStringsFr().loginTitle, 'Taalim Console Dashboard');
      expect(ConsoleStringsEn().navPlatformTitle, 'Taalim Console');
      expect(ConsoleStringsFr().navPlatformTitle, 'Taalim Console');
    });

    test('Bundled console logo asset exists', () async {
      final data = await rootBundle.load('assets/images/app_logo.png');
      expect(data.lengthInBytes, greaterThan(1000));
    });

    testWidgets('ConsoleSidebar renders bundled Pic 2 asset logo', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformProvider.overrideWith(_TestPlatformNotifier.new),
          ],
          child: const MaterialApp(
            home: Scaffold(body: ConsoleSidebar(currentRoute: '/dashboard')),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Taalim Console'), findsOneWidget);
      final img = tester.widget<Image>(find.byType(Image));
      expect((img.image as AssetImage).assetName, 'assets/images/app_logo.png');
    });

    testWidgets('ConsoleLoginScreen renders Pic 2 logo on loading and login card', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            consoleAuthProvider.overrideWith(_LoadingConsoleAuthNotifier.new),
          ],
          child: const MaterialApp(home: ConsoleLoginScreen()),
        ),
      );
      await tester.pump();

      expect(find.text('Taalim Console Dashboard'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            consoleAuthProvider.overrideWith(_UnauthConsoleAuthNotifier.new),
          ],
          child: const MaterialApp(home: ConsoleLoginScreen()),
        ),
      );
      await tester.pump();

      expect(find.text('Taalim Console Dashboard'), findsOneWidget);
      final img = tester.widget<Image>(find.byType(Image));
      expect((img.image as AssetImage).assetName, 'assets/images/app_logo.png');
    });
  });
}
