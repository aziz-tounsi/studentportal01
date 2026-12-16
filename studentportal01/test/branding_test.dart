import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:student_portal/core/l10n/app_localizations.dart';
import 'package:student_portal/presentation/widgets/school_logo_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Talim student app branding', () {
    test('AppLocalizations reports Talim as appName and Timo for AI assistant in EN, FR, and AR', () {
      expect(AppLocalizations(const Locale('en')).appName, 'Talim');
      expect(AppLocalizations(const Locale('fr')).appName, 'Talim');
      expect(AppLocalizations(const Locale('ar')).appName, 'Talim');
      expect(AppLocalizations(const Locale('en')).translate('ai_assistant_name'), 'Timo');
      expect(AppLocalizations(const Locale('fr')).translate('ai_assistant_name'), 'Timo');
      expect(AppLocalizations(const Locale('ar')).translate('ai_assistant_name'), 'Timo');
      expect(AppLocalizations(const Locale('en')).translate('feature_ai_title'), contains('Timo'));
      expect(AppLocalizations(const Locale('fr')).translate('feature_ai_title'), contains('Timo'));

      for (final code in ['en', 'fr', 'ar']) {
        final l10n = AppLocalizations(Locale(code));
        expect(l10n.translate('privacy_policy'), isNot('privacy_policy'));
        expect(l10n.translate('privacy_policy_body'), contains('Talim'));
        expect(l10n.translate('account_data_deletion'), isNot('account_data_deletion'));
        expect(l10n.translate('contact_administration'), isNot('contact_administration'));
      }
    });

    test('Bundled default app logo asset exists', () async {
      final data = await rootBundle.load(SchoolLogoWidget.defaultLogoAsset);
      expect(data.lengthInBytes, greaterThan(1000));
    });

    testWidgets('SchoolLogoWidget falls back to default Talim logo asset', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: SchoolLogoWidget(logoUrl: null, size: 84)),
          ),
        ),
      );
      await tester.pump();

      final img = tester.widget<Image>(find.byType(Image));
      expect(img.image, isA<AssetImage>());
      expect(
        (img.image as AssetImage).assetName,
        SchoolLogoWidget.defaultLogoAsset,
      );
    });
  });
}
