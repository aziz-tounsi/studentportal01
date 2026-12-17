import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'niveau_helper.dart';

/// Canonical Tunisian curriculum niveau codes shared in `public.niveaux`.
const Set<String> kCanonicalNiveauCodes = {
  '1P', '2P', '3P', '4P', '5P', '6P',
  '7B', '8B', '9B',
  '1S', '2S', '3S', '4S',
};

bool isCanonicalNiveauCode(String? code) =>
    code != null && kCanonicalNiveauCodes.contains(code.trim().toUpperCase());

class SchoolNiveauxSignal {
  final String? schoolId;
  final Set<String> classNiveauIds;
  final Set<String> teacherNiveauIds;
  final Set<String> planNiveauIds;
  final Set<String> userNiveauCodes;
  final Set<String> hiddenIds;
  final Set<String> hiddenCodes;
  final Set<String> addedIds;

  const SchoolNiveauxSignal({
    required this.schoolId,
    this.classNiveauIds = const {},
    this.teacherNiveauIds = const {},
    this.planNiveauIds = const {},
    this.userNiveauCodes = const {},
    this.hiddenIds = const {},
    this.hiddenCodes = const {},
    this.addedIds = const {},
  });

  Set<String> get usedNiveauIds => {
        ...classNiveauIds,
        ...teacherNiveauIds,
        ...planNiveauIds,
        ...addedIds,
      };
}

class SchoolNiveauxScope {
  static String _hiddenIdsKey(String schoolId) => 'hidden_niveau_ids_$schoolId';
  static String _hiddenCodesKey(String schoolId) => 'hidden_niveau_codes_$schoolId';
  static String _addedIdsKey(String schoolId) => 'added_niveau_ids_$schoolId';

  static Future<({Set<String> hiddenIds, Set<String> hiddenCodes, Set<String> addedIds})>
      getPrefs(String? schoolId) async {
    if (schoolId == null || schoolId.isEmpty) {
      return (hiddenIds: <String>{}, hiddenCodes: <String>{}, addedIds: <String>{});
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      return (
        hiddenIds: (prefs.getStringList(_hiddenIdsKey(schoolId)) ?? const <String>[]).toSet(),
        hiddenCodes: (prefs.getStringList(_hiddenCodesKey(schoolId)) ?? const <String>[])
            .map((e) => e.toUpperCase())
            .toSet(),
        addedIds: (prefs.getStringList(_addedIdsKey(schoolId)) ?? const <String>[]).toSet(),
      );
    } catch (_) {
      return (hiddenIds: <String>{}, hiddenCodes: <String>{}, addedIds: <String>{});
    }
  }

  static Future<void> hideNiveaux(
    String? schoolId, {
    Iterable<String> ids = const [],
    Iterable<String> codes = const [],
  }) async {
    if (schoolId == null || schoolId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final idSet = (prefs.getStringList(_hiddenIdsKey(schoolId)) ?? const <String>[]).toSet()
        ..addAll(ids.where((e) => e.isNotEmpty));
      final codeSet = (prefs.getStringList(_hiddenCodesKey(schoolId)) ?? const <String>[])
          .map((e) => e.toUpperCase())
          .toSet()
        ..addAll(codes.where((e) => e.isNotEmpty).map((e) => e.toUpperCase()));
      final addedSet = (prefs.getStringList(_addedIdsKey(schoolId)) ?? const <String>[]).toSet()
        ..removeAll(ids);
      await prefs.setStringList(_hiddenIdsKey(schoolId), idSet.toList());
      await prefs.setStringList(_hiddenCodesKey(schoolId), codeSet.toList());
      await prefs.setStringList(_addedIdsKey(schoolId), addedSet.toList());
    } catch (_) {}
  }

  static Future<void> recordAddedNiveau(
    String? schoolId, {
    required String id,
    String? code,
  }) async {
    if (schoolId == null || schoolId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final hiddenIds = (prefs.getStringList(_hiddenIdsKey(schoolId)) ?? const <String>[]).toSet()
        ..remove(id);
      final hiddenCodes = (prefs.getStringList(_hiddenCodesKey(schoolId)) ?? const <String>[])
          .map((e) => e.toUpperCase())
          .toSet();
      if (code != null && code.isNotEmpty) {
        hiddenCodes.remove(code.toUpperCase());
      }
      final addedIds = (prefs.getStringList(_addedIdsKey(schoolId)) ?? const <String>[]).toSet()
        ..add(id);
      await prefs.setStringList(_hiddenIdsKey(schoolId), hiddenIds.toList());
      await prefs.setStringList(_hiddenCodesKey(schoolId), hiddenCodes.toList());
      await prefs.setStringList(_addedIdsKey(schoolId), addedIds.toList());
    } catch (_) {}
  }

  /// Queries per-school `classes`, `users`, `teacher_assignments`, and `payment_pricing`
  /// to infer which global `niveaux` belong to [schoolId].
  static Future<SchoolNiveauxSignal> loadSignal(
    SupabaseClient client,
    String? schoolId,
  ) async {
    final prefsFuture = getPrefs(schoolId);
    if (schoolId == null || schoolId.isEmpty) {
      final p = await prefsFuture;
      return SchoolNiveauxSignal(
        schoolId: schoolId,
        hiddenIds: p.hiddenIds,
        hiddenCodes: p.hiddenCodes,
        addedIds: p.addedIds,
      );
    }

    Future<List<dynamic>> safeSelect(Future<dynamic> Function() query) async {
      try {
        final res = await query();
        return res is List ? res : const [];
      } catch (_) {
        return const [];
      }
    }

    final results = await Future.wait<dynamic>([
      prefsFuture,
      safeSelect(() => client.from('classes').select('niveau_id').eq('school_id', schoolId)),
      safeSelect(() => client.from('users').select('niveau_code').eq('school_id', schoolId)),
      safeSelect(() => client.from('teacher_assignments').select('niveau_id').eq('school_id', schoolId)),
      safeSelect(() => client.from('payment_pricing').select('niveau_id').eq('school_id', schoolId)),
    ]);

    final p = results[0] as ({Set<String> hiddenIds, Set<String> hiddenCodes, Set<String> addedIds});
    final classIds = <String>{
      for (final r in results[1] as List)
        if (r is Map && r['niveau_id'] != null) r['niveau_id'].toString(),
    };
    final userCodes = <String>{
      for (final r in results[2] as List)
        if (r is Map && r['niveau_code'] != null && r['niveau_code'].toString().trim().isNotEmpty)
          r['niveau_code'].toString().trim().toUpperCase(),
    };
    final teacherIds = <String>{
      for (final r in results[3] as List)
        if (r is Map && r['niveau_id'] != null) r['niveau_id'].toString(),
    };
    final planIds = <String>{
      for (final r in results[4] as List)
        if (r is Map && r['niveau_id'] != null) r['niveau_id'].toString(),
    };

    return SchoolNiveauxSignal(
      schoolId: schoolId,
      classNiveauIds: classIds,
      teacherNiveauIds: teacherIds,
      planNiveauIds: planIds,
      userNiveauCodes: userCodes,
      hiddenIds: p.hiddenIds,
      hiddenCodes: p.hiddenCodes,
      addedIds: p.addedIds,
    );
  }

  /// Filters raw `public.niveaux` rows strictly for a school.
  ///
  /// When [includeAllCanonicalIfUnused] is `false`, unused cycles on a configured
  /// school are excluded (e.g. a Primary-only school won't see Collège or Lycée).
  /// Non-canonical custom niveaux created by other schools are never shown unless
  /// directly used/added by this school.
  static List<Map<String, dynamic>> filterRawNiveaux(
    List<Map<String, dynamic>> rawNiveaux,
    SchoolNiveauxSignal signal, {
    bool strictUsedOnly = false,
  }) {
    final activeRows = rawNiveaux.where((n) {
      if (n['is_active'] == false) return false;
      final id = n['id']?.toString() ?? '';
      final code = n['code']?.toString().trim().toUpperCase() ?? '';
      if (signal.hiddenIds.contains(id)) return false;
      if (code.isNotEmpty && signal.hiddenCodes.contains(code)) return false;
      return true;
    }).toList();

    final usedIds = signal.usedNiveauIds;
    final usedCodes = signal.userNiveauCodes;
    final hasAnySchoolActivity = usedIds.isNotEmpty || usedCodes.isNotEmpty;

    final List<Map<String, dynamic>> filtered;
    if (strictUsedOnly) {
      final strictIds = {...signal.classNiveauIds, ...signal.planNiveauIds};
      if (strictIds.isNotEmpty || usedCodes.isNotEmpty) {
        filtered = activeRows.where((n) {
          final id = n['id']?.toString() ?? '';
          final code = n['code']?.toString().trim().toUpperCase() ?? '';
          return strictIds.contains(id) || (code.isNotEmpty && usedCodes.contains(code));
        }).toList();
      } else {
        filtered = const [];
      }
    } else if (hasAnySchoolActivity) {
      final activeCycles = <String>{};
      for (final n in activeRows) {
        final id = n['id']?.toString() ?? '';
        final code = n['code']?.toString().trim().toUpperCase() ?? '';
        final cycle = n['cycle']?.toString().trim().toLowerCase() ?? '';
        if (cycle.isNotEmpty &&
            (usedIds.contains(id) || (code.isNotEmpty && usedCodes.contains(code)))) {
          activeCycles.add(cycle);
        }
      }
      filtered = activeRows.where((n) {
        final id = n['id']?.toString() ?? '';
        final code = n['code']?.toString().trim().toUpperCase() ?? '';
        final cycle = n['cycle']?.toString().trim().toLowerCase() ?? '';
        if (usedIds.contains(id) || (code.isNotEmpty && usedCodes.contains(code))) {
          return true;
        }
        return isCanonicalNiveauCode(code) && activeCycles.contains(cycle);
      }).toList();
    } else {
      filtered = activeRows.where((n) {
        final id = n['id']?.toString() ?? '';
        final code = n['code']?.toString().trim().toUpperCase() ?? '';
        return isCanonicalNiveauCode(code) || signal.addedIds.contains(id);
      }).toList();
    }

    filtered.sort((a, b) {
      final aKey = (a['code'] ?? a['name'] ?? '').toString();
      final bKey = (b['code'] ?? b['name'] ?? '').toString();
      final cmp = getNiveauSortOrder(aKey).compareTo(getNiveauSortOrder(bKey));
      if (cmp != 0) return cmp;
      final aOrd = (a['display_order'] as num?)?.toInt() ?? 999;
      final bOrd = (b['display_order'] as num?)?.toInt() ?? 999;
      return aOrd.compareTo(bOrd);
    });

    return filtered;
  }
}
