import 'package:flutter_test/flutter_test.dart';
import 'package:student_portal/data/services/ai_service.dart';

void main() {
  group('Timo AI Reply Sanitizer & History Hygiene', () {
    test('strips closed reasoning tags and keeps final clean reply', () {
      const raw = '<think>Let me check the timetable.</think>\n## 📅 جدول الغد\n- **08:00-09:30** : Histoire · Salle 101';
      expect(
        sanitizeStudentReply(raw),
        '## 📅 جدول الغد\n- **08:00-09:30** : Histoire · Salle 101',
      );

      const gemmaTagged = '<|thought|>Checking Wednesday slots<|/thought|>**10.02/20**\nMoyenne générale Semestre 1';
      expect(
        sanitizeStudentReply(gemmaTagged),
        '**10.02/20**\nMoyenne générale Semestre 1',
      );
    });

    test('strips unclosed truncated reasoning tags', () {
      const truncated = '<thought>The user is asking about tomorrow';
      expect(sanitizeStudentReply(truncated), isEmpty);

      const withTrailingOpenTag = 'Moyenne : **10.02/20**\n<think>Wait let me double check';
      expect(sanitizeStudentReply(withTrailingOpenTag), 'Moyenne : **10.02/20**');
    });

    test('rejects leaked calendar-math scratchpad without tags', () {
      const leakedPrompt = '''
The user is asking in Arabic: "ما هو جدولي غداً؟" which means "What is my schedule tomorrow?"

Today's date is 15/12/2026. Tomorrow is 16/12/2026. I need to figure out what day of the week 16/12/2026 is.
2020: leap year, 366 days -> Jan 1 2021 = Friday
Looking at the timetable for Mercredi:
• 08:00:00-09:30:00: Histoire
''';
      expect(sanitizeStudentReply(leakedPrompt), isEmpty);
      expect(sanitizeStudentReply('thought\nLet me calculate tomorrow'), isEmpty);
    });

    test('preserves valid French, Arabic, and English Timo cards', () {
      const validFr = '📊 Moyenne générale : **10.02/20** (Semestre 1, coeff 12.0)';
      const validAr = '## 📅 جدول الأوقات ليوم الأربعاء\n- **08:00 - 09:30** : Histoire · Salle 101';
      const validEn = '## 📊 Overall Average\n- **10.02/20** · Coeff **12.0**';

      expect(sanitizeStudentReply(validFr), validFr);
      expect(sanitizeStudentReply(validAr), validAr);
      expect(sanitizeStudentReply(validEn), validEn);
    });

    test('sanitizeConversationHistory strips poisoned assistant turns', () {
      final history = [
        {'role': 'user', 'content': 'ما هو جدولي غداً؟'},
        {
          'role': 'assistant',
          'content': 'The user is asking in Arabic... Let me calculate...',
        },
        {'role': 'user', 'content': 'Quelle est ma moyenne ?'},
        {
          'role': 'assistant',
          'content': '📊 Moyenne générale : **10.02/20**',
        },
      ];

      final cleaned = sanitizeConversationHistory(history);
      expect(cleaned.length, 3);
      expect(cleaned[0]['content'], 'ما هو جدولي غداً؟');
      expect(cleaned[1]['content'], 'Quelle est ma moyenne ?');
      expect(cleaned[2]['content'], '📊 Moyenne générale : **10.02/20**');
    });
  });
}
