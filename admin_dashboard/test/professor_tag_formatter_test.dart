import 'package:flutter_test/flutter_test.dart';
import 'package:admin_dashboard/core/utils/professor_tag_formatter.dart';

void main() {
  group('deriveClassShortcut & shortenProfessorClassLabel', () {
    test('derives concise shortcuts for accented and compound class names', () {
      expect(deriveClassShortcut('1ère-Sanefer'), '1-SAN');
      expect(deriveClassShortcut('2ème année Primaire'), '2P');
      expect(deriveClassShortcut('6ème-Taftoufa'), '6-TAF');
      expect(deriveClassShortcut('1A'), '1A');
    });

    test('prefers persisted classes.short_name when present', () {
      expect(
        shortenProfessorClassLabel(
          '4ème Année Lynne',
          shortName: '4-LYN',
        ),
        '4-LYN',
      );
      expect(
        shortenProfessorClassLabel('5ème-Chebba', shortName: null),
        '5-CHE',
      );
    });
  });
}
