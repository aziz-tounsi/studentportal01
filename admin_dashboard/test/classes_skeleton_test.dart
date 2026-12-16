import 'package:admin_dashboard/presentation/widgets/skeleton_loader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'ClassesSkeletonLoader keeps page panels and button solid without whole-page Opacity flicker',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: ClassesSkeletonLoader()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      // Header text and primary button should not be wrapped in an animated Opacity flicker
      final buttonTextFinder = find.text('Nouvelle classe');
      expect(buttonTextFinder, findsOneWidget);
      expect(
        find.ancestor(of: buttonTextFinder, matching: find.byType(ShimmerLoading)),
        findsNothing,
      );

      final totalStudentsLabel = find.text('TOTAL ÉTUDIANTS');
      expect(totalStudentsLabel, findsOneWidget);
      expect(
        find.ancestor(of: totalStudentsLabel, matching: find.byType(ShimmerLoading)),
        findsNothing,
      );

      final classesTitle = find.text('Toutes les classes');
      expect(classesTitle, findsOneWidget);
      expect(
        find.ancestor(of: classesTitle, matching: find.byType(ShimmerLoading)),
        findsNothing,
      );

      // Each skeleton card container keeps its white card surface solid while its
      // inner placeholder Column shimmers
      expect(find.byType(ShimmerLoading), findsWidgets);
    },
  );
}
