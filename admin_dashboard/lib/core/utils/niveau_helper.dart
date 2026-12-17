/// Helpers for formatting and sorting Tunisian curriculum levels (Primaire, Collège, Secondaire)
/// without confusing Primaire (`1P`..`6P`, e.g. `4P` = 4ème Primaire) with Secondaire (`4S` = Bac).

String getSectionShortLabel(String? sectionCode) {
  if (sectionCode == null) return '';
  switch (sectionCode.trim().toUpperCase()) {
    case 'M':
    case 'MATH':
    case 'MATHÉMATIQUES':
      return 'Math';
    case 'SE':
    case 'SC':
    case 'SCIENCES':
    case 'SCIENCES EXPÉRIMENTALES':
      return 'Sc.Exp';
    case 'T':
    case 'TECH':
    case 'TECHNIQUE':
    case 'SCIENCES TECHNIQUES':
      return 'Tech';
    case 'I':
    case 'INFO':
    case 'INFORMATIQUE':
    case 'SCIENCES DE L\'INFORMATIQUE':
      return 'Info';
    case 'E':
    case 'ECO':
    case 'ÉCO':
    case 'ÉCONOMIE':
    case 'ÉCONOMIE ET GESTION':
      return 'Éco';
    case 'L':
    case 'LETTRES':
      return 'Lettres';
    case 'SP':
    case 'SPORT':
      return 'Sport';
    default:
      return sectionCode.trim();
  }
}

/// Short canonical display label for a curriculum `code` (`1P`..`6P`, `7B`..`9B`, `1S`..`4S`).
String? formatNiveauCodeShort(String? code) {
  if (code == null) return null;
  switch (code.trim().toUpperCase()) {
    case '1P':
      return '1ère Primaire';
    case '2P':
      return '2ème Primaire';
    case '3P':
      return '3ème Primaire';
    case '4P':
      return '4ème Primaire';
    case '5P':
      return '5ème Primaire';
    case '6P':
      return '6ème Primaire';
    case '7B':
      return '7ème';
    case '8B':
      return '8ème';
    case '9B':
      return '9ème';
    case '1S':
      return '1ère';
    case '2S':
      return '2ème';
    case '3S':
      return '3ème';
    case '4S':
    case 'BAC':
      return 'Bac';
    default:
      return null;
  }
}

/// Full French label for a curriculum `code` or raw niveau string.
String formatNiveauFullName(String? raw, {String? code}) {
  final upperCode = (code ?? '').trim().toUpperCase();
  final clean = (raw ?? '').trim();
  final target = upperCode.isNotEmpty ? upperCode : clean.toUpperCase();
  if (target.isEmpty) return '';

  const fullByCode = <String, String>{
    '1P': '1ère année primaire',
    '2P': '2ème année primaire',
    '3P': '3ème année primaire',
    '4P': '4ème année primaire',
    '5P': '5ème année primaire',
    '6P': '6ème année primaire',
    '7B': '7ème année de base',
    '8B': '8ème année de base',
    '9B': '9ème année de base',
    '1S': '1ère année secondaire',
    '2S': '2ème année secondaire',
    '3S': '3ème année secondaire',
    '4S': '4ème année (Bac)',
    'BAC': '4ème année (Bac)',
  };

  if (fullByCode.containsKey(upperCode)) return fullByCode[upperCode]!;
  if (fullByCode.containsKey(clean.toUpperCase())) return fullByCode[clean.toUpperCase()]!;

  final lower = clean.toLowerCase();
  final gradeNum = _extractLeadingGradeNumber(lower);

  if (lower.contains('primaire') || lower.contains('prim')) {
    if (gradeNum == 1) return '1ère année primaire';
    if (gradeNum != null && gradeNum >= 2 && gradeNum <= 6) {
      return '${gradeNum}ème année primaire';
    }
  }
  if (lower.contains('base') || gradeNum == 7 || gradeNum == 8 || gradeNum == 9) {
    if (gradeNum != null && gradeNum >= 7 && gradeNum <= 9) {
      return '${gradeNum}ème année de base';
    }
  }
  if (lower.contains('bac') || (gradeNum == 4 && lower.contains('secondaire'))) {
    return '4ème année (Bac)';
  }
  if (lower.contains('secondaire')) {
    if (gradeNum == 1) return '1ère année secondaire';
    if (gradeNum == 2 || gradeNum == 3) return '${gradeNum}ème année secondaire';
    if (gradeNum == 4) return '4ème année (Bac)';
  }

  // Fallback for standalone abbreviations when neither cycle nor code is explicit
  if (target == '7') return '7ème année de base';
  if (target == '8') return '8ème année de base';
  if (target == '9') return '9ème année de base';
  if (target.startsWith('1')) return '1ère année secondaire';
  if (target.startsWith('2')) return '2ème année secondaire';
  if (target.startsWith('3')) return '3ème année secondaire';
  if (target.contains('BAC')) return '4ème année (Bac)';
  return clean;
}

/// Short display label for a user's niveau, strictly respecting `niveauCode`
/// (`1P`..`6P` vs `1S`..`4S`) before inspecting class names or free-text `niveau`.
String formatUserNiveauDisplay({
  String? niveauCode,
  String? niveau,
  String? className,
  String? sectionCode,
}) {
  final byCode = formatNiveauCodeShort(niveauCode);
  if (byCode != null) {
    final upperCode = niveauCode!.trim().toUpperCase();
    final isSecondaire = upperCode.endsWith('S') || upperCode == 'BAC';
    if (isSecondaire && sectionCode != null && sectionCode.trim().isNotEmpty) {
      return '$byCode ${getSectionShortLabel(sectionCode)}';
    }
    return byCode;
  }

  if (niveau != null && niveau.trim().isNotEmpty) {
    return shortenNiveauLabel(niveau);
  }

  if (className != null && className.trim().isNotEmpty) {
    final lower = className.toLowerCase();
    final gradeNum = _extractLeadingGradeNumber(lower);
    if (lower.contains('primaire') || lower.contains('prim') || RegExp(r'\b[1-6]p\b').hasMatch(lower)) {
      if (gradeNum == 1 || lower.contains('1p')) return '1ère Primaire';
      if (gradeNum != null && gradeNum >= 2 && gradeNum <= 6) return '${gradeNum}ème Primaire';
    }
    if (lower.contains('bac') || RegExp(r'\b4s\b').hasMatch(lower)) return 'Bac';
    if (lower.contains('7') || RegExp(r'\b7b\b').hasMatch(lower)) return '7ème';
    if (lower.contains('8') || RegExp(r'\b8b\b').hasMatch(lower)) return '8ème';
    if (lower.contains('9') || RegExp(r'\b9b\b').hasMatch(lower)) return '9ème';
    if (gradeNum == 4) return '4ème';
    if (gradeNum == 5 || gradeNum == 6) return '${gradeNum}ème Primaire';
    if (gradeNum == 1) return '1ère';
    if (gradeNum == 2) return '2ème';
    if (gradeNum == 3) return '3ème';
  }

  return '-';
}

/// Shortens a niveau label string while preserving Primaire (`1ère Primaire`..`6ème Primaire`)
/// vs Secondaire (`4ème Année (Bac)` -> `Bac`).
String shortenNiveauLabel(String raw) {
  final clean = raw.trim();
  if (clean.isEmpty) return '-';
  final byCode = formatNiveauCodeShort(clean);
  if (byCode != null) return byCode;

  final lower = clean.toLowerCase();
  final gradeNum = _extractLeadingGradeNumber(lower);

  if (lower.contains('primaire') || lower.contains('prim')) {
    if (gradeNum == 1) return '1ère Primaire';
    if (gradeNum != null && gradeNum >= 2 && gradeNum <= 6) return '${gradeNum}ème Primaire';
  }
  if (lower.contains('7ème') || lower.contains('7eme') || gradeNum == 7) return '7ème';
  if (lower.contains('8ème') || lower.contains('8eme') || gradeNum == 8) return '8ème';
  if (lower.contains('9ème') || lower.contains('9eme') || gradeNum == 9) return '9ème';
  if (lower.contains('bac') || (lower.contains('4ème') && !lower.contains('primaire') && !lower.contains('prim'))) {
    // Only treat as Bac if explicitly Bac or Secondaire, not ambiguous prima/4eme
    if (lower.contains('bac') || lower.contains('secondaire')) return 'Bac';
    return '4ème';
  }
  if (lower.contains('1ère') || lower.contains('1ere')) return lower.contains('sec') ? '1ère S' : '1ère';
  if (lower.contains('2ème') || lower.contains('2eme')) return lower.contains('sec') ? '2ème S' : '2ème';
  if (lower.contains('3ème') || lower.contains('3eme')) return lower.contains('sec') ? '3ème S' : '3ème';
  if (gradeNum == 5) return '5ème Primaire';
  if (gradeNum == 6) return '6ème Primaire';
  return clean.length > 14 ? clean.substring(0, 14) : clean;
}

/// Stable Tunisian curriculum sort key across Primaire (1..6), Collège (10..30), Secondaire (40..70).
int getNiveauSortOrder(String? str) {
  if (str == null || str.trim().isEmpty) return 999;
  final s = str.toLowerCase().trim();

  // Primaire codes & names (must precede generic 1..4 digits)
  for (int i = 1; i <= 6; i++) {
    if (s == '${i}p' || s.startsWith('${i}p ') || s.contains('primaire') && _extractLeadingGradeNumber(s) == i) {
      return i;
    }
  }
  if (s.contains('primaire')) return 7;

  // Collège (7ème, 8ème, 9ème de base)
  if (s == '7b' || s.startsWith('7b') || s.contains('7') || s.contains('sept')) return 10;
  if (s == '8b' || s.startsWith('8b') || s.contains('8') || s.contains('huit')) return 20;
  if (s == '9b' || s.startsWith('9b') || s.contains('9') || s.contains('neuf')) return 30;

  // Secondaire (1ère..3ème, 4ème Bac)
  if (s == '1s' || s.startsWith('1s') || s.contains('1') || s.contains('prem')) return 40;
  if (s == '2s' || s.startsWith('2s') || s.contains('2') || s.contains('deux')) return 50;
  if (s == '3s' || s.startsWith('3s') || s.contains('3') || s.contains('trois')) return 60;
  if (s == '4s' || s.startsWith('4s') || s.contains('bac') || s.contains('4') || s.contains('quatre')) return 70;

  return 999;
}

int? _extractLeadingGradeNumber(String text) {
  final match = RegExp(r'(?:^|\b)([1-9])(?:\s*(?:ère|ere|ème|eme|e|p|b|s)\b|\s|-|$)').firstMatch(text);
  if (match == null) return null;
  return int.tryParse(match.group(1)!);
}
