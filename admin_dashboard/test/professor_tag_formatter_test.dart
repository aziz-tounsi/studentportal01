import 'package:admin_dashboard/core/utils/professor_tag_formatter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('resolveBulkVisibilityActions', () {
    test('returns no actions when selection is empty', () {
      final result = resolveBulkVisibilityActions(const []);
      expect(result.showVisibleAction, isFalse);
      expect(result.showHideAction, isFalse);
    });

    test('shows only hide action when all selected professors are visible', () {
      final result = resolveBulkVisibilityActions(const [
        {'id': 'p1', 'visible_in_student_app': true},
        {'id': 'p2'}, // default visible when null
      ]);
      expect(result.showVisibleAction, isFalse);
      expect(result.showHideAction, isTrue);
    });

    test('shows only reveal action when all selected professors are hidden', () {
      final result = resolveBulkVisibilityActions(const [
        {'id': 'p1', 'visible_in_student_app': false},
        {'id': 'p2', 'visible_in_student_app': false},
      ]);
      expect(result.showVisibleAction, isTrue);
      expect(result.showHideAction, isFalse);
    });

    test('shows both actions when selection mixes visible and hidden professors', () {
      final result = resolveBulkVisibilityActions(const [
        {'id': 'p1', 'visible_in_student_app': true},
        {'id': 'p2', 'visible_in_student_app': false},
      ]);
      expect(result.showVisibleAction, isTrue);
      expect(result.showHideAction, isTrue);
    });
  });

  group('Professor tag shortcut formatters', () {
    test('shortenProfessorSubjectLabel maps long French subjects without ellipsis', () {
      expect(shortenProfessorSubjectLabel('Sciences de la vie et de la terre'), 'SVT');
      expect(shortenProfessorSubjectLabel('Éducation physique et sportive'), 'EPS');
      expect(shortenProfessorSubjectLabel('Histoire et géographie'), 'Hist.-Géo');
      expect(shortenProfessorSubjectLabel('Domaine des mathématiques'), 'Dom. Maths');
      expect(shortenProfessorSubjectLabel('Éducation islamique'), 'Éd. Islam.');
      expect(shortenProfessorSubjectLabel('Mathématiques'), 'Mathématiques');

      final customLong = shortenProfessorSubjectLabel(
        'Introduction avancée à la programmation orientée objet',
      );
      expect(customLong.length, lessThanOrEqualTo(15));
      expect(customLong.contains('...'), isFalse);
      expect(customLong.contains('…'), isFalse);
    });

    test('shortenProfessorNiveauLabel uses short code or compact label', () {
      expect(shortenProfessorNiveauLabel('1ère année primaire', code: '1P'), '1P');
      final noCode = shortenProfessorNiveauLabel('4ème année (Baccalauréat Sciences)');
      expect(noCode.length, lessThanOrEqualTo(10));
      expect(noCode.contains('...'), isFalse);
    });

    test('shortenProfessorClassLabel preserves distinguishing suffix without ellipsis', () {
      expect(shortenProfessorClassLabel('1AP-A'), '1AP-A');
      final compact = shortenProfessorClassLabel('1ère année primaire - Groupe B');
      expect(compact, endsWith('-Groupe B'));
      expect(compact.length, lessThanOrEqualTo(14));
      expect(compact.contains('...'), isFalse);
    });
  });
}
