import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:platform_console/core/services/pwa_manager.dart';
import 'package:platform_console/presentation/widgets/pwa_controls.dart';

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
  testWidgets('PwaUpdateBanner and PwaSidebarActions show update and install controls cleanly',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pwaManagerProvider.overrideWith(_UpdateReadyPwaManager.new),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                PwaUpdateBanner(forceWebUi: true),
                PwaSidebarActions(forceWebUi: true),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('Mettre à jour'), findsOneWidget);
    expect(find.text('Installer sur PC'), findsOneWidget);
    expect(find.text('Mise à jour prête'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
