import 'niveau_helper.dart';

/// Determines which opposite bulk student-app visibility action(s) should be
/// shown in the professors selection toolbar.
///
/// - When all selected professors are currently hidden, show only "Rendre visibles".
/// - When all selected professors are currently visible, show only "Masquer".
/// - When the selection contains a mix of both, show both actions.
({bool showVisibleAction, bool showHideAction}) resolveBulkVisibilityActions(
  Iterable<Map<String, dynamic>> selectedProfessors,
) {
  final list = selectedProfessors.toList();
  if (list.isEmpty) {
    return (showVisibleAction: false, showHideAction: false);
  }
  final allHidden = list.every((p) => p['visible_in_student_app'] == false);
  final allVisible = list.every((p) => p['visible_in_student_app'] != false);
  if (allHidden) return (showVisibleAction: true, showHideAction: false);
  if (allVisible) return (showVisibleAction: false, showHideAction: true);
  return (showVisibleAction: true, showHideAction: true);
}

const Map<String, String> _exactSubjectShortcuts = {
  'sciences de la vie et de la terre': 'SVT',
  'education physique et sportive': 'EPS',
  'éducation physique et sportive': 'EPS',
  'histoire-geographie': 'Hist.-Géo',
  'histoire-géographie': 'Hist.-Géo',
  'histoire et geographie': 'Hist.-Géo',
  'histoire et géographie': 'Hist.-Géo',
  'histoire geographie': 'Hist.-Géo',
  'histoire géographie': 'Hist.-Géo',
  'physique-chimie': 'Phys.-Chim.',
  'sciences physiques': 'Sc. Phys.',
  'domaine de la langue arabe': 'Dom. Arabe',
  'domaine de la langue francaise': 'Dom. Français',
  'domaine de la langue française': 'Dom. Français',
  'domaine des langues etrangeres': 'Dom. Langues',
  'domaine des langues étrangères': 'Dom. Langues',
  'domaine des sciences': 'Dom. Sciences',
  'domaine des mathematiques': 'Dom. Maths',
  'domaine des mathématiques': 'Dom. Maths',
  'eveil scientifique': 'Éveil Sc.',
  'éveil scientifique': 'Éveil Sc.',
  'education islamique': 'Éd. Islam.',
  'éducation islamique': 'Éd. Islam.',
  'education civique': 'Éd. Civique',
  'éducation civique': 'Éd. Civique',
  'education artistique': 'Éd. Artist.',
  'éducation artistique': 'Éd. Artist.',
  'education musicale': 'Éd. Mus.',
  'éducation musicale': 'Éd. Mus.',
  'education technologique': 'Éd. Tech.',
  'éducation technologique': 'Éd. Tech.',
  'mathematiques': 'Maths',
  'mathématiques': 'Maths',
  'informatique': 'Info',
  'philosophie': 'Philo',
  'economie et gestion': 'Éco-Gest.',
  'économie et gestion': 'Éco-Gest.',
};

const Map<String, String> _wordAbbreviations = {
  'domaine': 'Dom.',
  'langue': 'Lg.',
  'langues': 'Lg.',
  'education': 'Éd.',
  'éducation': 'Éd.',
  'science': 'Sc.',
  'sciences': 'Sc.',
  'scientifique': 'Sc.',
  'scientifiques': 'Sc.',
  'mathematiques': 'Maths',
  'mathématiques': 'Maths',
  'informatique': 'Info',
  'technologie': 'Tech.',
  'technologique': 'Tech.',
  'physique': 'Phys.',
  'physiques': 'Phys.',
  'chimie': 'Chim.',
  'histoire': 'Hist.',
  'geographie': 'Géo.',
  'géographie': 'Géo.',
  'philosophie': 'Philo',
  'economie': 'Éco',
  'économie': 'Éco',
  'gestion': 'Gest.',
  'francais': 'Fr.',
  'français': 'Fr.',
  'francaise': 'Fr.',
  'française': 'Fr.',
  'anglais': 'Ang.',
  'anglaise': 'Ang.',
  'islamique': 'Isl.',
  'civique': 'Civ.',
  'sportive': 'Sport',
  'musicale': 'Mus.',
  'artistique': 'Art.',
  'plastique': 'Plast.',
};

const Set<String> _stopWords = {
  'de',
  'du',
  'des',
  'la',
  'le',
  'les',
  'et',
  'a',
  'à',
  'en',
  'pour',
};

/// Returns a concise readable label (never truncated with `...`) for a subject
/// or speciality pill inside the professors table.
String shortenProfessorSubjectLabel(
  String fullName, {
  String? code,
  int maxLength = 15,
}) {
  final cleanName = fullName.trim();
  if (cleanName.isEmpty) return '';
  if (cleanName.length <= maxLength) return cleanName;

  final normalized = cleanName.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final exact = _exactSubjectShortcuts[normalized];
  if (exact != null && exact.length <= maxLength) return exact;

  final cleanCode = code?.trim() ?? '';
  if (cleanCode.isNotEmpty &&
      !cleanCode.contains('_') &&
      cleanCode.length <= 12) {
    return cleanCode;
  }

  // Tokenize without French articles/connectors (`l'`, `d'`, `de`, `la`, ...)
  final withoutElisions = normalized.replaceAll(RegExp(r"\b[ld]['’]"), '');
  final rawWords = withoutElisions
      .split(RegExp(r'[\s/]+'))
      .where((w) => w.isNotEmpty && !_stopWords.contains(w))
      .toList();

  if (rawWords.isEmpty) {
    return cleanCode.isNotEmpty ? cleanCode : cleanName;
  }

  final mapped = rawWords.map((w) {
    final abbr = _wordAbbreviations[w];
    if (abbr != null) return abbr;
    return '${w[0].toUpperCase()}${w.substring(1)}';
  }).toList();

  final joined = mapped.join(' ');
  if (joined.length <= maxLength) return joined;

  // Progressively compact longer words after the first until it fits cleanly.
  final compacted = <String>[];
  for (var i = 0; i < mapped.length; i++) {
    final token = mapped[i];
    if (token.length <= 4) {
      compacted.add(token);
    } else {
      compacted.add('${token.substring(0, 3)}.');
    }
  }
  final compactedJoined = compacted.take(3).join(' ');
  if (compactedJoined.length <= maxLength) return compactedJoined;

  // Final deterministic fallback: crisp uppercase initials.
  final initials = rawWords
      .take(4)
      .map((w) => w[0].toUpperCase())
      .join();
  return initials.length <= maxLength
      ? initials
      : initials.substring(0, maxLength);
}

/// Returns a short niveau pill label (prefers canonical code like `1P`, `7B`).
String shortenProfessorNiveauLabel(String raw, {String? code}) {
  final cleanCode = code?.trim() ?? '';
  if (cleanCode.isNotEmpty && cleanCode.length <= 10) return cleanCode;

  final clean = raw.trim();
  if (clean.isEmpty) return '';
  if (clean.length <= 10) return clean;

  final mapped = formatNiveauCodeShort(clean);
  if (mapped != null && mapped.length <= 10) return mapped;

  return shortenProfessorSubjectLabel(clean, code: code, maxLength: 10);
}

/// Derives a crisp, consistent class shortcut from a class name (e.g. `4eme-Lynne` -> `4-LYN`).
String deriveClassShortcut(
  String className, {
  String? niveauCode,
  int maxLength = 10,
}) {
  var clean = className.trim();
  if (clean.isEmpty) {
    final code = niveauCode?.trim() ?? '';
    return code.isNotEmpty ? code.toUpperCase() : 'CLS';
  }

  final norm = clean
      .toUpperCase()
      .replaceAll(RegExp(r'[ÉÈÊË]'), 'E')
      .replaceAll(RegExp(r'[ÀÂÄ]'), 'A')
      .replaceAll(RegExp(r'[ÔÖ]'), 'O')
      .replaceAll(RegExp(r'[ÙÛÜ]'), 'U')
      .replaceAll(RegExp(r'[ÎÏ]'), 'I')
      .replaceAll('Ç', 'C');

  final hasVerboseWord = RegExp(
    r'(ERE|EME|ANNEE|PRIMAIRE|BASE|COLLEGE|LYCEE|GROUPE|CLASSE)',
  ).hasMatch(norm);
  if (norm.length <= 8 && !hasVerboseWord && !norm.contains(' ')) {
    return norm;
  }

  final tokens = norm.split(RegExp(r'[\s\-_/]+'));
  String gradePart = '';
  final restParts = <String>[];
  const stopWords = {
    'ANNEE',
    'DE',
    'DU',
    'DES',
    'LA',
    'LE',
    'LES',
    'EN',
    'ET',
    'CLASSE',
    'GROUPE',
    'GRP',
    'SECTION',
  };

  for (final rawTok in tokens) {
    final w = rawTok.trim();
    if (w.isEmpty || stopWords.contains(w)) continue;

    if (gradePart.isEmpty && RegExp(r'^[0-9]+(ERE|EME|ER|E)?$').hasMatch(w)) {
      gradePart = w.replaceAll(RegExp(r'[^0-9]'), '');
      continue;
    }

    if (w == 'PRIMAIRE' || w == 'PRIM') {
      if (RegExp(r'^[0-9]+$').hasMatch(gradePart)) {
        gradePart = '${gradePart}P';
      } else {
        restParts.add('P');
      }
      continue;
    }
    if (w == 'BASE') {
      if (RegExp(r'^[0-9]+$').hasMatch(gradePart)) {
        gradePart = '${gradePart}B';
      } else {
        restParts.add('B');
      }
      continue;
    }
    if (w == 'COLLEGE' || w == 'COL') {
      if (RegExp(r'^[0-9]+$').hasMatch(gradePart)) {
        gradePart = '${gradePart}C';
      } else {
        restParts.add('C');
      }
      continue;
    }
    if (w == 'LYCEE' || w == 'SECONDAIRE' || w == 'SEC') {
      if (RegExp(r'^[0-9]+$').hasMatch(gradePart)) {
        gradePart = '${gradePart}S';
      } else {
        restParts.add('S');
      }
      continue;
    }

    restParts.add(w.length <= 3 ? w : w.substring(0, 3));
  }

  String result;
  if (gradePart.isNotEmpty && restParts.isNotEmpty) {
    result = '$gradePart-${restParts.join('-')}';
  } else if (gradePart.isNotEmpty) {
    final nCode = niveauCode?.trim() ?? '';
    result = (nCode.isNotEmpty && gradePart.length == 1)
        ? nCode.toUpperCase()
        : gradePart;
  } else if (restParts.isNotEmpty) {
    result = restParts.join('-');
  } else {
    final alnum = norm.replaceAll(RegExp(r'[^A-Z0-9]'), '');
    result = alnum.length <= 6 ? alnum : alnum.substring(0, 6);
  }

  if (result.length > maxLength) {
    result = result.substring(0, maxLength);
  }
  return result.isNotEmpty ? result : 'CLS';
}

/// Returns a concise class label, preferring persisted `classes.short_name`.
String shortenProfessorClassLabel(
  String className, {
  String? shortName,
  int maxLength = 14,
}) {
  final saved = shortName?.trim() ?? '';
  if (saved.isNotEmpty) return saved;
  return deriveClassShortcut(className, maxLength: maxLength);
}
