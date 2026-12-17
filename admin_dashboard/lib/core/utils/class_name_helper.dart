import 'package:supabase_flutter/supabase_flutter.dart';

/// Generates non-repetitive class names from a grade level and optional section
/// code, and checks uniqueness against existing classes in the school.
abstract final class ClassNameHelper {
  static String normalize(String name) =>
      name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static String prefixFor({required String gradeCode, String? sectionCode}) {
    final trimmedGrade = gradeCode.trim();
    final trimmedSection = sectionCode?.trim() ?? '';
    if (trimmedGrade.isEmpty) return trimmedSection;
    if (trimmedSection.isNotEmpty) return '$trimmedGrade-$trimmedSection';
    return trimmedGrade;
  }

  /// Returns the lowest `<prefix>-<n>` (starting at 1) that does not match any
  /// existing class name in the school (case- and whitespace-insensitive).
  static String generateNextClassName({
    required String gradeCode,
    String? sectionCode,
    required Iterable<String> existingNames,
  }) {
    final base = prefixFor(gradeCode: gradeCode, sectionCode: sectionCode);
    if (base.isEmpty) return '';

    final taken = existingNames
        .map(normalize)
        .where((n) => n.isNotEmpty)
        .toSet();
    int counter = 1;
    while (taken.contains(normalize('$base-$counter'))) {
      counter++;
    }
    return '$base-$counter';
  }

  static bool isDuplicateName(
    String candidate,
    Iterable<String> existingNames, {
    String? excludeName,
  }) {
    final normCandidate = normalize(candidate);
    if (normCandidate.isEmpty) return false;
    final normExclude = excludeName != null ? normalize(excludeName) : null;
    if (normExclude != null && normCandidate == normExclude) return false;
    return existingNames.any((name) => normalize(name) == normCandidate);
  }

  /// Server-side uniqueness guard so repetitive class names cannot be saved
  /// even across stale UI state or concurrent tabs.
  static Future<void> ensureUniqueInSchool(
    SupabaseClient client, {
    required String schoolId,
    required String name,
    String? excludeClassId,
  }) async {
    final existingRows = await client
        .from('classes')
        .select('id, name, is_active')
        .eq('school_id', schoolId);
    final existingNames = (existingRows as List)
        .where(
          (r) =>
              (excludeClassId == null ||
                  r['id']?.toString() != excludeClassId) &&
              r['is_active'] != false,
        )
        .map((r) => r['name']?.toString() ?? '')
        .where((n) => n.isNotEmpty);

    if (isDuplicateName(name, existingNames)) {
      throw Exception(
        'Une classe portant le nom "${name.trim()}" existe déjà dans cet établissement.',
      );
    }
  }
}
