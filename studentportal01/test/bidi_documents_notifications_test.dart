import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:student_portal/core/services/notification_service.dart';
import 'package:student_portal/core/utils/bidi_text_helper.dart';
import 'package:student_portal/data/models/document_model.dart';
import 'package:student_portal/presentation/widgets/adaptive_glass.dart';
import 'package:student_portal/presentation/widgets/skeleton_network_image.dart';

void main() {
  group('BidiTextHelper', () {
    test('uses LTR when Latin letters or digits come first', () {
      expect(
        BidiTextHelper.resolveInputDirection('hello.world-1@school.app'),
        TextDirection.ltr,
      );
      expect(
        BidiTextHelper.resolveInputDirection('25 123 456'),
        TextDirection.ltr,
      );
      expect(
        BidiTextHelper.resolveInputDirection('STU-2026-0001'),
        TextDirection.ltr,
      );
    });

    test('uses RTL when Arabic letters come first and falls back cleanly', () {
      expect(
        BidiTextHelper.resolveInputDirection('مرحبا hello!'),
        TextDirection.rtl,
      );
      expect(
        BidiTextHelper.resolveInputDirection('\uFB50\uFE8D'),
        TextDirection.rtl,
      );
      expect(
        BidiTextHelper.resolveInputDirection('élève.test@école.tn'),
        TextDirection.ltr,
      );
      expect(
        BidiTextHelper.resolveInputDirection('', emptyFallback: TextDirection.rtl),
        TextDirection.rtl,
      );
      expect(
        BidiTextHelper.resolveInputDirection('', emptyFallback: TextDirection.ltr),
        TextDirection.ltr,
      );
    });

    test('resolveInputBidi keeps cursor on right in Arabic UI while keeping symbols glued to Latin/digits', () {
      // Empty Arabic field starts on the right with RTL direction.
      final emptyAr = BidiTextHelper.resolveInputBidi('', isRtlUi: true);
      expect(emptyAr.align, TextAlign.right);
      expect(emptyAr.direction, TextDirection.rtl);

      // Email/symbol/phone/password typed in Arabic UI keeps cursor right-aligned
      // AND uses LTR paragraph direction so '.', '@', '-', '!' stay next to chars.
      final emailAr = BidiTextHelper.resolveInputBidi(
        'user.name@school-1.tn!',
        isRtlUi: true,
      );
      expect(emailAr.align, TextAlign.right);
      expect(emailAr.direction, TextDirection.ltr);

      final forcedLtrInAr = BidiTextHelper.resolveInputBidi(
        '',
        isRtlUi: true,
        forceLtrParagraph: true,
      );
      expect(forcedLtrInAr.align, TextAlign.right);
      expect(forcedLtrInAr.direction, TextDirection.ltr);

      // French/English UI keeps standard LTR start alignment unless user types Arabic.
      final frenchInLtr = BidiTextHelper.resolveInputBidi(
        'bonjour!',
        isRtlUi: false,
      );
      expect(frenchInLtr.align, TextAlign.start);
      expect(frenchInLtr.direction, TextDirection.ltr);

      final arabicInLtr = BidiTextHelper.resolveInputBidi(
        'السلام عليكم!',
        isRtlUi: false,
      );
      expect(arabicInLtr.align, TextAlign.right);
      expect(arabicInLtr.direction, TextDirection.rtl);
    });
  });

  group('DocumentModel multi-file & clean title', () {
    test('strips legacy (1/2) suffix from displayTitle', () {
      final doc = DocumentModel(
        id: 'doc-1',
        schoolId: 'school-1',
        title: 'dra chnya (1/2)',
        category: 'exams',
        fileUrl: 'https://example.com/1.pdf',
        fileName: '1.pdf',
        createdAt: DateTime.utc(2026, 12, 18, 20, 0),
      );
      expect(doc.displayTitle, 'dra chnya');
    });

    test('groupLegacyBatches merges (1/2) and (2/2) into one card with both files', () {
      final t = DateTime.utc(2026, 12, 18, 20, 0, 10);
      final d1 = DocumentModel(
        id: 'doc-1',
        schoolId: 'school-1',
        classId: 'cls-1',
        title: 'dra chnya (1/2)',
        category: 'exams',
        fileUrl: 'https://example.com/a.pdf',
        fileName: 'a.pdf',
        fileSize: 1024,
        createdAt: t,
      );
      final d2 = DocumentModel(
        id: 'doc-2',
        schoolId: 'school-1',
        classId: 'cls-1',
        title: 'dra chnya (2/2)',
        category: 'exams',
        fileUrl: 'https://example.com/b.jpg',
        fileName: 'b.jpg',
        fileSize: 2048,
        createdAt: t.add(const Duration(seconds: 2)),
      );

      final grouped = DocumentModel.groupLegacyBatches([d1, d2]);
      expect(grouped.length, 1);
      expect(grouped.first.displayTitle, 'dra chnya');
      expect(grouped.first.effectiveAttachments.length, 2);
      expect(grouped.first.allDocumentIds, ['doc-1', 'doc-2']);
    });
  });

  group('LocalNotificationService.buildTargetRoute', () {
    test('routes payments and timetable_slots to their screens', () {
      expect(
        LocalNotificationService.buildTargetRoute(
          table: 'payments',
          recordId: 'pay-1',
        ),
        '/mon-solde',
      );
      expect(
        LocalNotificationService.buildTargetRoute(
          table: 'payment_plans',
          recordId: 'plan-1',
        ),
        '/mon-solde',
      );
      expect(
        LocalNotificationService.buildTargetRoute(
          table: 'timetable_slots',
          recordId: 'slot-1',
        ),
        '/emploi',
      );
      expect(
        LocalNotificationService.buildTargetRoute(
          table: 'grades',
          recordId: 'grade-1',
        ),
        '/resultats',
      );
    });
  });

  group('GlassEffectHelper global frosted blur policy', () {
    testWidgets('skips zero-sigma ImageFiltered and preserves live blur on Android', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Column(
              children: [
                GlassEffectHelper.adaptiveMotionBlur(
                  sigma: 0,
                  child: const Text('no-saveLayer'),
                ),
                GlassEffectHelper.adaptiveMotionBlur(
                  sigma: 8,
                  child: const Text('android-motion'),
                ),
                GlassEffectHelper.adaptiveBlur(
                  sigmaX: 20,
                  sigmaY: 20,
                  child: const Text('android-card'),
                ),
              ],
            ),
          ),
        );
        // Zero-sigma skips ImageFiltered; non-zero sigma keeps real blur on Android
        expect(find.byType(ImageFiltered), findsOneWidget);
        expect(find.byType(BackdropFilter), findsOneWidget);
        expect(find.text('android-card'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('preserves live BackdropFilter on iOS for non-zero sigma', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: GlassEffectHelper.adaptiveBlur(
              sigmaX: 18,
              sigmaY: 18,
              child: const Text('ios-card'),
            ),
          ),
        );
        expect(find.byType(BackdropFilter), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('BlurredBackdropNetworkImage card preview', () {
    testWidgets('uses enlarged blurred backdrop and centered uncropped BoxFit.contain foreground', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 340,
                child: BlurredBackdropNetworkImage(
                  imageUrl: 'https://example.com/poster.png',
                  height: 152,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(BlurredBackdropNetworkImage), findsOneWidget);
      expect(find.byType(ImageFiltered), findsOneWidget);

      final images = tester
          .widgetList<CachedNetworkImage>(find.byType(CachedNetworkImage))
          .toList();
      expect(images.length, 2);

      // Enlarged blurred cover background with single-axis cache decode
      final bg = images[0];
      expect(bg.fit, BoxFit.cover);
      expect(bg.memCacheWidth, isNotNull);
      expect(bg.memCacheHeight, isNull);

      // Centered full-content foreground with single-axis cache decode (never distorts proportions)
      final fg = images[1];
      expect(fg.fit, BoxFit.contain);
      expect(fg.alignment, Alignment.center);
      expect(fg.height, 152);
      expect(fg.memCacheWidth, isNull);
      expect(fg.memCacheHeight, isNotNull);
    });
  });
}
