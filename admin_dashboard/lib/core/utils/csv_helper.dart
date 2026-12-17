import 'dart:convert';
import 'dart:typed_data';

/// Shared RFC-4180 CSV parser & generator supporting UTF-8 BOM, Latin-1 fallback,
/// `,` / `;` delimiter auto-detection, quoted multiline cells, and alias-based
/// header mapping for bulk imports.
class CsvHelper {
  CsvHelper._();

  static const Map<String, String> _accentMap = {
    'à': 'a',
    'â': 'a',
    'ä': 'a',
    'á': 'a',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'î': 'i',
    'ï': 'i',
    'í': 'i',
    'ô': 'o',
    'ö': 'o',
    'ó': 'o',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ú': 'u',
    'ç': 'c',
    'ñ': 'n',
  };

  /// Decodes raw bytes into text (UTF-8 first, Latin-1 fallback) and strips BOM.
  static String decodeBytes(Uint8List bytes) {
    String text;
    try {
      text = utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      text = latin1.decode(bytes, allowInvalid: true);
    }
    if (text.startsWith('\uFEFF')) {
      text = text.substring(1);
    }
    return text;
  }

  /// Normalizes a header or lookup key by stripping BOM, accents, asterisks,
  /// parenthetical hints, and extra punctuation/whitespace.
  static String normalizeHeader(String raw) {
    var s = raw.replaceAll('\uFEFF', '').trim().toLowerCase();
    // Strip parenthetical hints such as "(optionnel - auto-généré)" or "(M/F)"
    s = s.replaceAll(RegExp(r'\([^)]*\)'), ' ');
    s = s.replaceAll('*', ' ');
    _accentMap.forEach((k, v) {
      s = s.replaceAll(k, v);
    });
    s = s.replaceAll(RegExp(r'[_/\-]+'), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s;
  }

  /// Detects the delimiter (`;`, `,`, or `\t`) from the first unquoted line.
  static String detectDelimiter(String content) {
    var inQuotes = false;
    var commas = 0;
    var semis = 0;
    var tabs = 0;

    for (var i = 0; i < content.length; i++) {
      final ch = content[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < content.length && content[i + 1] == '"') {
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (!inQuotes && (ch == '\n' || ch == '\r')) {
        if (commas > 0 || semis > 0 || tabs > 0) break;
      } else if (!inQuotes) {
        if (ch == ',') commas++;
        if (ch == ';') semis++;
        if (ch == '\t') tabs++;
      }
    }

    if (semis >= commas && semis >= tabs && semis > 0) return ';';
    if (tabs > commas && tabs > semis) return '\t';
    return ',';
  }

  /// Parses CSV text into rows using full RFC-4180 quote handling.
  static List<List<String>> parseRecords(String content, {String? delimiter}) {
    final clean = content.startsWith('\uFEFF') ? content.substring(1) : content;
    if (clean.trim().isEmpty) return const [];

    final sep = delimiter ?? detectDelimiter(clean);
    final rows = <List<String>>[];
    var currentRow = <String>[];
    final currentCell = StringBuffer();
    var inQuotes = false;
    var atCellStart = true;

    void flushCell() {
      currentRow.add(currentCell.toString().trim());
      currentCell.clear();
      atCellStart = true;
    }

    void flushRow() {
      flushCell();
      if (currentRow.any((c) => c.isNotEmpty)) {
        rows.add(currentRow);
      }
      currentRow = <String>[];
    }

    for (var i = 0; i < clean.length; i++) {
      final ch = clean[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < clean.length && clean[i + 1] == '"') {
            currentCell.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          currentCell.write(ch);
        }
      } else {
        if (ch == '"' && atCellStart) {
          inQuotes = true;
          atCellStart = false;
        } else if (ch == sep) {
          flushCell();
        } else if (ch == '\r') {
          if (i + 1 < clean.length && clean[i + 1] == '\n') {
            i++;
          }
          flushRow();
        } else if (ch == '\n') {
          flushRow();
        } else {
          if (ch != ' ' && ch != '\t') {
            atCellStart = false;
          }
          currentCell.write(ch);
        }
      }
    }

    if (currentCell.isNotEmpty || currentRow.isNotEmpty) {
      flushRow();
    }
    return rows;
  }

  /// Parses raw CSV bytes into trimmed non-empty rows.
  static List<List<String>> parseCsvBytes(Uint8List bytes) {
    return parseRecords(decodeBytes(bytes));
  }

  /// Maps canonical field names to 0-based column indexes from [headerRow].
  static Map<String, int> buildHeaderIndexMap(
    List<String> headerRow,
    Map<String, List<String>> fieldAliases,
  ) {
    final normalizedCells = headerRow.map(normalizeHeader).toList();
    final map = <String, int>{};

    fieldAliases.forEach((fieldKey, aliases) {
      final normAliases = aliases.map(normalizeHeader).toSet();
      for (var i = 0; i < normalizedCells.length; i++) {
        final cell = normalizedCells[i];
        if (cell.isEmpty) continue;
        if (normAliases.contains(cell)) {
          map[fieldKey] = i;
          break;
        }
      }
    });

    return map;
  }

  /// Returns true when [row] looks like a header row rather than data.
  static bool looksLikeHeaderRow(
    List<String> row,
    Map<String, List<String>> fieldAliases,
  ) {
    if (row.isEmpty) return false;
    final matched = buildHeaderIndexMap(row, fieldAliases);
    if (matched.length >= 2) return true;
    final firstNorm = normalizeHeader(row.first);
    for (final aliases in fieldAliases.values) {
      if (aliases.any((a) => normalizeHeader(a) == firstNorm)) {
        return true;
      }
    }
    return false;
  }

  /// Reads a cell safely from [row] using [headerMap] when available, or
  /// [fallbackIndex] when parsing headerless positional rows.
  static String readField(
    List<String> row,
    Map<String, int>? headerMap,
    String fieldKey, {
    int? fallbackIndex,
  }) {
    final idx = headerMap != null ? headerMap[fieldKey] : fallbackIndex;
    if (idx == null || idx < 0 || idx >= row.length) return '';
    return row[idx].trim();
  }

  /// Encodes rows into RFC-4180 CSV bytes with a UTF-8 BOM (`;`-delimited by
  /// default so Excel in French locales opens columns & accents properly).
  static Uint8List encodeCsvWithBom(
    List<List<String>> rows, {
    String separator = ';',
  }) {
    final buffer = StringBuffer();
    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      for (var c = 0; c < row.length; c++) {
        if (c > 0) buffer.write(separator);
        final cell = row[c];
        final needsQuotes = cell.contains(separator) ||
            cell.contains('"') ||
            cell.contains('\n') ||
            cell.contains('\r') ||
            cell.startsWith(' ') ||
            cell.endsWith(' ');
        if (needsQuotes) {
          buffer.write('"');
          buffer.write(cell.replaceAll('"', '""'));
          buffer.write('"');
        } else {
          buffer.write(cell);
        }
      }
      if (r < rows.length - 1) {
        buffer.write('\r\n');
      }
    }
    final encoded = utf8.encode(buffer.toString());
    return Uint8List.fromList([0xEF, 0xBB, 0xBF, ...encoded]);
  }
}
