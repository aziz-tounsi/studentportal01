import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:student_portal/main.dart';
import 'package:student_portal/presentation/widgets/startup_pill_loader.dart';

void main() {
  group('Student app startup splash screen & loader', () {
    testWidgets(
      'StartupAccessGuardScreen uses StartupPillLoader with no CircularProgressIndicator and no pink logo glow',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(home: StartupAccessGuardScreen()),
        );
        await tester.pump();

        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(StartupPillLoader), findsOneWidget);
        expect(find.text('Talim'), findsOneWidget);

        // Verify no Container wraps the logo with a BoxShadow glow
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

    test('studentportal01/web/index.html splash removes logo glow and uses pill progress bar', () {
      final html = File('web/index.html').readAsStringSync();
      expect(html, contains('splash-progress'));
      expect(html, contains('splashPillFill'));
      expect(html, isNot(contains('box-shadow: 0 12px 28px rgba(219, 0, 129, 0.22)')));
    });
  });
}
