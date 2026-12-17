import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:platform_console/presentation/widgets/startup_pill_loader.dart';

void main() {
  group('Platform console startup splash loader', () {
    testWidgets('StartupPillLoader renders pill progress and fills over time', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Center(child: StartupPillLoader())),
        ),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNothing);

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

    test('platform_console/web/index.html splash uses rounded-pill filling progress bar', () {
      final html = File('web/index.html').readAsStringSync();
      expect(html, contains('splash-progress'));
      expect(html, contains('splashPillFill'));
      expect(html, contains('border-radius: 999px'));
    });
  });
}
