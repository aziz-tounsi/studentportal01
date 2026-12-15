import 'package:flutter_test/flutter_test.dart';
import 'package:admin_dashboard/presentation/providers/documents_provider.dart';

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
}
