import 'package:admin_dashboard/data/services/school_branding_service.dart';
import 'package:admin_dashboard/presentation/widgets/school_logo_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Talim admin dashboard branding', () {
    test('Bundled default admin logo asset exists', () async {
      final data = await rootBundle.load(SchoolBrandingService.defaultLogoAsset);
      expect(data.lengthInBytes, greaterThan(1000));
    });

    testWidgets('SchoolLogoPreview renders default Talim logo asset', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: SchoolLogoPreview(logoUrl: null, size: 68)),
          ),
        ),
      );
      await tester.pump();

      final img = tester.widget<Image>(find.byType(Image));
      expect(img.image, isA<AssetImage>());
      expect(
        (img.image as AssetImage).assetName,
        SchoolBrandingService.defaultLogoAsset,
      );
    });
  });
}
