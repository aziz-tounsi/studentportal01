import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:admin_dashboard/presentation/providers/documents_provider.dart';
import 'package:admin_dashboard/presentation/widgets/skeleton_loader.dart';

void main() {
  group('Admin Document target metadata serialization & parsing', () {
    test('Formats and parses multi-student group documents cleanly', () {
      final formatted = DocumentsNotifier.formatDescription(
        userDescription: 'Liste des finalistes',
        semester: 2,
        uiType: 'administrative',
        students: const [
          DocumentRecipientStudent(id: 'u1', name: 'Ahmed', code: 'M001'),
          DocumentRecipientStudent(id: 'u2', name: 'Sarra', code: 'M002'),
        ],
      );

      final doc = Document.fromJson({
        'id': 'doc-multi',
        'school_id': 'sch-1',
        'class_id': null,
        'title': 'Convocation',
        'description': formatted,
        'category': 'administrative',
        'file_url': 'https://example.com/a.pdf',
        'file_name': 'a.pdf',
        'created_at': '2026-10-01T12:00:00Z',
      });

      expect(doc.isMultiStudent, isTrue);
      expect(doc.isStudentDedicated, isFalse);
      expect(doc.isGroupDedicated, isFalse);
      expect(doc.targetStudents, hasLength(2));
      expect(doc.targetStudents[0].id, 'u1');
      expect(doc.targetStudents[1].name, 'Sarra');
      expect(doc.cleanDescription, 'Liste des finalistes');
      expect(doc.targetLabel, 'Groupe (2 élèves)');
    });

    test('Formats and parses academic class-group documents cleanly', () {
      final formatted = DocumentsNotifier.formatDescription(
        userDescription: 'TP Architecture',
        semester: 1,
        uiType: 'courses',
        groupId: 'grp-1',
        groupName: 'Groupe A',
        groupClassName: '3ème Info',
      );

      final doc = Document.fromJson({
        'id': 'doc-grp',
        'school_id': 'sch-1',
        'class_id': 'cls-1',
        'classes': {'name': '3ème Info'},
        'title': 'TP 1',
        'description': formatted,
        'category': 'courses',
        'file_url': 'https://example.com/tp.pdf',
        'file_name': 'tp.pdf',
        'created_at': '2026-10-01T12:00:00Z',
      });

      expect(doc.isGroupDedicated, isTrue);
      expect(doc.isMultiStudent, isFalse);
      expect(doc.isStudentDedicated, isFalse);
      expect(doc.groupId, 'grp-1');
      expect(doc.groupName, 'Groupe A');
      expect(doc.cleanDescription, 'TP Architecture');
      expect(doc.targetLabel, '3ème Info • Groupe A');
    });

    test('Formats and parses single individual student documents cleanly', () {
      final formatted = DocumentsNotifier.formatDescription(
        userDescription: 'Attestation individuelle',
        semester: 1,
        uiType: 'attestation',
        studentId: 'stu-7',
        studentName: 'Youssef',
        studentCode: 'MAT77',
      );

      final doc = Document.fromJson({
        'id': 'doc-stu',
        'school_id': 'sch-1',
        'class_id': null,
        'title': 'Attestation',
        'description': formatted,
        'category': 'administrative',
        'file_url': 'https://example.com/att.pdf',
        'file_name': 'att.pdf',
        'created_at': '2026-10-01T12:00:00Z',
      });

      expect(doc.isStudentDedicated, isTrue);
      expect(doc.isMultiStudent, isFalse);
      expect(doc.studentId, 'stu-7');
      expect(doc.studentName, 'Youssef');
      expect(doc.studentCode, 'MAT77');
      expect(doc.cleanDescription, 'Attestation individuelle');
    });
  });

  group('generateAutoDocumentTitle', () {
    test('titles empty, photo-only, file-only, and mixed batches accurately', () {
      expect(generateAutoDocumentTitle(const []), 'Document reçu');

      expect(
        generateAutoDocumentTitle(const [
          DocumentAttachmentItem(
            fileUrl: 'https://example.com/photo.jpg?token=1',
            fileName: 'photo.jpg',
          ),
        ]),
        '1 photo reçue',
      );

      expect(
        generateAutoDocumentTitle(const [
          DocumentAttachmentItem(
            fileUrl: 'https://example.com/1',
            fileName: 'scan_1.png',
          ),
          DocumentAttachmentItem(
            fileUrl: 'https://example.com/2',
            mimeType: 'image/jpeg',
          ),
          DocumentAttachmentItem(
            fileUrl: 'https://example.com/3.heic',
          ),
        ]),
        '3 photos reçues',
      );

      expect(
        generateAutoDocumentTitle(const [
          DocumentAttachmentItem(
            fileUrl: 'https://example.com/devoir.pdf',
            fileName: 'devoir.pdf',
            mimeType: 'application/pdf',
          ),
        ]),
        '1 fichier reçu',
      );

      expect(
        generateAutoDocumentTitle(const [
          DocumentAttachmentItem(
            fileUrl: 'https://example.com/a.pdf',
            fileName: 'a.pdf',
          ),
          DocumentAttachmentItem(
            fileUrl: 'https://example.com/b.docx',
            fileName: 'b.docx',
          ),
        ]),
        '2 fichiers reçus',
      );

      expect(
        generateAutoDocumentTitle(const [
          DocumentAttachmentItem(
            fileUrl: 'https://example.com/a.jpg',
            fileName: 'a.jpg',
          ),
          DocumentAttachmentItem(
            fileUrl: 'https://example.com/b.webp',
            fileName: 'b.webp',
          ),
          DocumentAttachmentItem(
            fileUrl: 'https://example.com/c.pdf',
            fileName: 'c.pdf',
          ),
        ]),
        '2 photos et 1 fichier reçus',
      );

      expect(
        generateAutoDocumentTitle(const [
          DocumentAttachmentItem(
            fileUrl: 'https://example.com/a.png',
            fileName: 'a.png',
          ),
          DocumentAttachmentItem(
            fileUrl: 'https://example.com/b.pdf',
            fileName: 'b.pdf',
          ),
          DocumentAttachmentItem(
            fileUrl: 'https://example.com/c.xlsx',
            fileName: 'c.xlsx',
          ),
        ]),
        '1 photo et 2 fichiers reçus',
      );
    });
  });

  group('Emploi du temps skeleton loaders', () {
    testWidgets('TimetableSidebarSkeleton and TimetableGridSkeleton render without overflow or errors', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 280,
                  height: 750,
                  child: TimetableSidebarSkeleton(),
                ),
                Expanded(
                  child: SizedBox(
                    height: 750,
                    child: TimetableGridSkeleton(),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(TimetableSidebarSkeleton), findsOneWidget);
      expect(find.byType(TimetableGridSkeleton), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
