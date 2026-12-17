import 'dart:io';

import 'package:admin_dashboard/presentation/widgets/startup_pill_loader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Admin dashboard startup splash screen & loader', () {
    testWidgets(
      'AdminStartupGuardScreen uses StartupPillLoader with no CircularProgressIndicator and no logo glow',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(home: AdminStartupGuardScreen()),
        );
        await tester.pump();

        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(StartupPillLoader), findsOneWidget);
        expect(find.text('Talim'), findsOneWidget);

        final decoratedContainers = tester.widgetList<Container>(
          find.byType(Container),
        );
        for (final container in decoratedContainers) {
          final dec = container.decoration;
          if (dec is BoxDecoration) {
            expect(dec.boxShadow ?? const [], isEmpty);
          }
        }
      },
    );

    testWidgets('StartupPillLoader fills smoothly over time', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Center(child: StartupPillLoader())),
        ),
      );
      await tester.pump();

      final initialBox = tester.widget<FractionallySizedBox>(
        find.byKey(const ValueKey('startup_pill_fill')),
      );
      final initialWidth = initialBox.widthFactor!;

      await tester.pump(const Duration(milliseconds: 900));
      final midBox = tester.widget<FractionallySizedBox>(
        find.byKey(const ValueKey('startup_pill_fill')),
      );
      expect(midBox.widthFactor!, greaterThan(initialWidth));
    });

    test('admin_dashboard/web/index.html splash uses rounded-pill filling progress bar', () {
      final html = File('web/index.html').readAsStringSync();
      expect(html, contains('splash-progress'));
      expect(html, contains('splashPillFill'));
      expect(html, contains('border-radius: 999px'));
    });
  });
}
