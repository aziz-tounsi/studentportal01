import 'package:admin_dashboard/core/services/pwa_manager.dart';
import 'package:admin_dashboard/presentation/widgets/pwa_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _UpdateReadyPwaManager extends PwaManager {
  @override
  PwaState build() {
    return const PwaState(
      currentVersion: '1.0.0+1',
      latestVersion: '1.0.1+2',
      updateAvailable: true,
      canInstall: true,
    );
  }
}

void main() {
  testWidgets('PwaUpdateBanner and PwaSettingsCard show update and install controls cleanly',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pwaManagerProvider.overrideWith(_UpdateReadyPwaManager.new),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  PwaUpdateBanner(forceWebUi: true),
                  PwaSettingsCard(forceWebUi: true),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Mettre à jour'), findsNWidgets(2));
    expect(find.text('Installer sur PC'), findsOneWidget);
    expect(find.text('Mise à jour prête (1.0.1+2)'), findsOneWidget);
    expect(find.textContaining('Nouvelle mise à jour disponible (1.0.1+2)'), findsOneWidget);

    final bannerMaterial = tester.widget<Material>(
      find.descendant(
        of: find.byType(PwaUpdateBanner),
        matching: find.byWidgetPredicate(
          (w) => w is Material && w.color == const Color(0xFFF8FAFC),
        ),
      ),
    );
    expect(bannerMaterial.color, const Color(0xFFF8FAFC));

    final cta = tester.widget<FilledButton>(
      find.descendant(
        of: find.byType(PwaUpdateBanner),
        matching: find.byType(FilledButton),
      ),
    );
    expect(cta.style?.elevation?.resolve({}), 0);
    expect(cta.style?.shadowColor?.resolve({}), Colors.transparent);
    expect(cta.style?.backgroundColor?.resolve({}), const Color(0xFF111827));

    expect(find.text('v1.0.0+1'), findsNothing);
    expect(find.text('App PC • v1.0.0+1'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
