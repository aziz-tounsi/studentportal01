import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:student_portal/core/services/notification_service.dart';
import 'package:student_portal/core/utils/bidi_text_helper.dart';
import 'package:student_portal/data/models/document_model.dart';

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
        BidiTextHelper.resolveInputDirection('', emptyFallback: TextDirection.rtl),
        TextDirection.rtl,
      );
      expect(
        BidiTextHelper.resolveInputDirection('', emptyFallback: TextDirection.ltr),
        TextDirection.ltr,
      );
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
}
