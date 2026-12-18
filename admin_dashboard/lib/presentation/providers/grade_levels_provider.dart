import 'dart:async' show unawaited;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/config/supabase_config.dart';
import '../../core/config/school_context.dart';
import '../../core/utils/class_name_helper.dart';
import '../../core/utils/niveau_helper.dart';
import '../../core/utils/school_niveaux_scope.dart';
import '../../data/models/academic_models.dart';
import '../../data/services/school_data_seeder.dart';
import 'auth_provider.dart';
import 'curriculum_provider.dart';

// ==================== STATE ====================
class GradeLevelsState {
  final List<GradeLevelModel> gradeLevels;
  final List<SectionModel> sections;
  final List<ExamTypeModel> examTypes;
  final String? selectedLevelType;
  final String searchQuery;

  GradeLevelsState({
    this.gradeLevels = const [],
    this.sections = const [],
    this.examTypes = const [],
    this.selectedLevelType,
    this.searchQuery = '',
  });

  List<GradeLevelModel> get filtered {
    var result = gradeLevels;

    if (selectedLevelType != null) {
      result = result.where((g) => g.levelType == selectedLevelType).toList();
    }

    if (searchQuery.isNotEmpty) {
      final query = searchQuery.toLowerCase();
      result = result
          .where(
            (g) =>
                g.name.toLowerCase().contains(query) ||
                g.code.toLowerCase().contains(query),
          )
          .toList();
    }

    return result..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
  }

  List<GradeLevelModel> _filteredByType(String levelType) {
    var result = gradeLevels.where((g) => g.levelType == levelType).toList();
    if (searchQuery.isNotEmpty) {
      final q = searchQuery.toLowerCase();
      result = result
          .where(
            (g) =>
                g.name.toLowerCase().contains(q) ||
                g.code.toLowerCase().contains(q),
          )
          .toList();
    }
    return result..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
  }

  List<GradeLevelModel> get primaireGrades => _filteredByType('primaire');

  List<GradeLevelModel> get collegeGrades => _filteredByType('college');

  List<GradeLevelModel> get secondaireGrades => _filteredByType('secondaire');

  List<SectionModel> get filteredSections {
    if (searchQuery.isEmpty) return sections;
    final q = searchQuery.toLowerCase();
    return sections.where((s) =>
      s.name.toLowerCase().contains(q) ||
      s.code.toLowerCase().contains(q) ||
      (s.description?.toLowerCase().contains(q) ?? false)
    ).toList();
  }

  List<ExamTypeModel> get filteredExamTypes {
    if (searchQuery.isEmpty) return examTypes;
    final q = searchQuery.toLowerCase();
    return examTypes.where((e) =>
      e.name.toLowerCase().contains(q) ||
      (e.code?.toLowerCase().contains(q) ?? false) ||
      (e.description?.toLowerCase().contains(q) ?? false)
    ).toList();
  }

  GradeLevelsState copyWith({
    List<GradeLevelModel>? gradeLevels,
    List<SectionModel>? sections,
    List<ExamTypeModel>? examTypes,
    String? selectedLevelType,
    String? searchQuery,
    bool clearLevelTypeFilter = false,
  }) => GradeLevelsState(
    gradeLevels: gradeLevels ?? this.gradeLevels,
    sections: sections ?? this.sections,
    examTypes: examTypes ?? this.examTypes,
    selectedLevelType: clearLevelTypeFilter
        ? null
        : (selectedLevelType ?? this.selectedLevelType),
    searchQuery: searchQuery ?? this.searchQuery,
  );
}

// ==================== PROVIDER ====================
final gradeLevelsProvider =
    AsyncNotifierProvider<GradeLevelsNotifier, GradeLevelsState>(
      GradeLevelsNotifier.new,
    );

class GradeLevelsNotifier extends AsyncNotifier<GradeLevelsState> {
  @override
  Future<GradeLevelsState> build() async {
    final tenant = ref.watch(authTenantProvider);
    if (!tenant.isAuthenticated || tenant.schoolId == null) {
      return GradeLevelsState();
    }
    return _load();
  }

  Future<String?> _getSchoolId(dynamic supabase) {
    return SchoolContext.resolveSchoolIdNullable(SupabaseConfig.client, ref);
  }

  Future<GradeLevelsState> _load() async {
    final supabase = SupabaseConfig.adminClient;
    final schoolId = await _getSchoolId(supabase);

    // Ensure baseline academic_years / buildings / subjects / curriculum without
    // blocking grade-level UI loads (seeder itself memoizes per schoolId).
    if (schoolId != null) {
      unawaited(SchoolDataSeeder.seedSchool(client: supabase, schoolId: schoolId));
    }

    Future<List<dynamic>> safeList(Future<dynamic> future, String label) async {
      try {
        final res = await future;
        return (res as List?) ?? const [];
      } catch (e) {
        debugPrint('GradeLevels: Failed to load $label: $e');
        return const [];
      }
    }

    final signalFuture = SchoolNiveauxScope.loadSignal(supabase, schoolId);
    final results = await Future.wait<List<dynamic>>([
      safeList(
        supabase
            .from('niveaux')
            .select('''
              *,
              niveau_sections(
                sections(*)
              )
            ''')
            .eq('is_active', true)
            .order('display_order'),
        'niveaux',
      ),
      if (schoolId != null)
        safeList(
          supabase
              .from('classes')
              .select('id, name, section_id, niveau_id, sections(name)')
              .eq('school_id', schoolId)
              .eq('is_active', true),
          'school classes',
        )
      else
        Future.value(const []),
      if (schoolId != null)
        safeList(
          supabase
              .from('enrollments')
              .select('class_id')
              .eq('school_id', schoolId)
              .eq('is_active', true),
          'enrollments',
        )
      else
        Future.value(const []),
      safeList(
        supabase
            .from('sections')
            .select()
            .eq('is_active', true)
            .order('display_order'),
        'sections',
      ),
      if (schoolId != null)
        safeList(
          supabase
              .from('exam_types')
              .select()
              .eq('school_id', schoolId)
              .eq('is_active', true)
              .order('name'),
          'exam_types',
        )
      else
        Future.value(const []),
    ]);
    final signal = await signalFuture;

    final rawGrades = results[0]
        .map((g) => Map<String, dynamic>.from(g as Map))
        .toList();
    final gradesResp = rawGrades.where((g) {
      final id = g['id']?.toString() ?? '';
      final code = g['code']?.toString().trim().toUpperCase() ?? '';
      if (signal.hiddenIds.contains(id)) return false;
      if (code.isNotEmpty && signal.hiddenCodes.contains(code)) return false;
      return isCanonicalNiveauCode(code) || signal.usedNiveauIds.contains(id);
    }).toList()
      ..sort((a, b) {
        final aKey = (a['code'] ?? a['name'] ?? '').toString();
        final bKey = (b['code'] ?? b['name'] ?? '').toString();
        final cmp = getNiveauSortOrder(aKey).compareTo(getNiveauSortOrder(bKey));
        if (cmp != 0) return cmp;
        final aOrd = (a['display_order'] as num?)?.toInt() ?? 999;
        final bOrd = (b['display_order'] as num?)?.toInt() ?? 999;
        return aOrd.compareTo(bOrd);
      });

    final schoolClasses = results[1]
        .map((c) => Map<String, dynamic>.from(c as Map))
        .toList();

    final Map<String, int> classStudentCounts = {};
    for (final e in results[2]) {
      final cid = e['class_id'] as String?;
      if (cid != null) {
        classStudentCounts[cid] = (classStudentCounts[cid] ?? 0) + 1;
      }
    }

    // Group classes and student counts into each niveau
    for (final g in gradesResp) {
      final nid = g['id'] as String;
      final classesForNiveau =
          schoolClasses.where((c) => c['niveau_id'] == nid).toList();
      for (final c in classesForNiveau) {
        c['student_count'] = classStudentCounts[c['id']] ?? 0;
      }
      g['classes'] = classesForNiveau;
    }

    final grades = gradesResp
        .map((g) => GradeLevelModel.fromJson(g))
        .toList();
    final sections = results[3]
        .map((s) => SectionModel.fromJson(s))
        .toList();
    final examTypes = results[4]
        .map((e) => ExamTypeModel.fromJson(e))
        .toList();

    return GradeLevelsState(
      gradeLevels: grades,
      sections: sections,
      examTypes: examTypes,
    );
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
  }

  void setLevelTypeFilter(String? levelType) {
    state.whenData((s) {
      state = AsyncData(
        s.copyWith(
          selectedLevelType: levelType,
          clearLevelTypeFilter: levelType == null,
        ),
      );
    });
  }

  void setSearch(String query) {
    state.whenData((s) {
      state = AsyncData(s.copyWith(searchQuery: query));
    });
  }

  // ==================== GRADE LEVEL CRUD ====================
  Future<void> _syncNiveauSections(
    dynamic admin,
    String niveauId,
    List<String> sectionIds,
  ) async {
    await admin.from('niveau_sections').delete().eq('niveau_id', niveauId);
    if (sectionIds.isEmpty) return;
    await admin.from('niveau_sections').insert(
          sectionIds
              .toSet()
              .map(
                (sid) => {
                  'niveau_id': niveauId,
                  'section_id': sid,
                  'is_active': true,
                },
              )
              .toList(),
        );
  }

  Future<String> _upsertGradeLevelRecord(
    dynamic admin,
    GradeLevelModel grade, {
    String? explicitId,
    List<String>? sectionIds,
  }) async {
    final payload = grade.toJson();
    String? targetId = explicitId;

    if (targetId == null || targetId.isEmpty) {
      final existing = await admin
          .from('niveaux')
          .select('id')
          .eq('code', grade.code)
          .maybeSingle();
      if (existing != null) {
        targetId = existing['id']?.toString();
      }
    }

    late final Map<String, dynamic> row;
    if (targetId != null && targetId.isNotEmpty) {
      row = await admin
          .from('niveaux')
          .update(payload)
          .eq('id', targetId)
          .select('id')
          .single();
    } else {
      row = await admin
          .from('niveaux')
          .insert(payload)
          .select('id')
          .single();
    }

    final savedId = row['id'].toString();
    final schoolId = await _getSchoolId(admin);
    await SchoolNiveauxScope.recordAddedNiveau(
      schoolId,
      id: savedId,
      code: grade.code,
    );
    if (sectionIds != null) {
      await _syncNiveauSections(
        admin,
        savedId,
        grade.hasSections ? sectionIds : const [],
      );
    }
    return savedId;
  }

  Future<void> addGradeLevel(
    GradeLevelModel grade, {
    List<String>? sectionIds,
  }) async {
    final previous = state.value;
    final tempId = 'temp_${DateTime.now().microsecondsSinceEpoch}';
    final optimisticGrade = GradeLevelModel(
      id: grade.id.isNotEmpty ? grade.id : tempId,
      name: grade.name,
      code: grade.code,
      levelType: grade.levelType,
      hasSections: grade.hasSections,
      orderIndex: grade.orderIndex,
      description: grade.description,
      isActive: true,
    );
    state.whenData((s) {
      final existsIdx = s.gradeLevels.indexWhere((g) => g.code == grade.code);
      final updated = [...s.gradeLevels];
      if (existsIdx >= 0) {
        updated[existsIdx] = optimisticGrade;
      } else {
        updated.add(optimisticGrade);
      }
      state = AsyncData(s.copyWith(gradeLevels: updated));
    });
    try {
      final savedId = await _upsertGradeLevelRecord(
        SupabaseConfig.adminClient,
        grade,
        sectionIds: sectionIds,
      );
      ref.invalidate(curriculumProvider);
      final fresh = await _load();
      state = AsyncData(fresh);
      if (savedId.isEmpty) {
        // unreachable; keeps savedId referenced cleanly
      }
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> updateGradeLevel(
    String id,
    GradeLevelModel grade, {
    List<String>? sectionIds,
  }) async {
    final previous = state.value;
    state.whenData((s) {
      final updated = s.gradeLevels
          .map((g) => g.id == id ? grade : g)
          .toList();
      state = AsyncData(s.copyWith(gradeLevels: updated));
    });
    try {
      await _upsertGradeLevelRecord(
        SupabaseConfig.adminClient,
        grade,
        explicitId: id,
        sectionIds: sectionIds,
      );
      ref.invalidate(curriculumProvider);
      state = AsyncData(await _load());
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> ensureCyclePresets(
    String levelType, {
    List<String> allSectionIds = const [],
  }) async {
    final admin = SupabaseConfig.adminClient;
    for (final preset in EducationCyclePresets.forLevelType(levelType)) {
      final grade = GradeLevelModel(
        id: '',
        name: preset.name,
        code: preset.code,
        levelType: preset.levelType,
        hasSections: preset.hasSections,
        orderIndex: preset.orderIndex,
        isActive: true,
      );
      await _upsertGradeLevelRecord(
        admin,
        grade,
        sectionIds: preset.hasSections ? allSectionIds : const [],
      );
    }
    ref.invalidate(curriculumProvider);
    state = AsyncData(await _load());
  }

  Future<void> deleteGradeLevel(String id) => deleteGradeLevels([id]);

  /// Per-school deletion of one or more grade levels without mutating the
  /// shared global `public.niveaux` table for other tenant schools.
  Future<void> deleteGradeLevels(List<String> ids) async {
    if (ids.isEmpty) return;
    final previous = state.value;
    final idSet = ids.toSet();
    final targetGrades =
        previous?.gradeLevels.where((g) => idSet.contains(g.id)).toList() ?? const <GradeLevelModel>[];
    final codes = targetGrades.map((g) => g.code).where((c) => c.isNotEmpty).toList();

    state.whenData((s) {
      final updated = s.gradeLevels.where((g) => !idSet.contains(g.id)).toList();
      state = AsyncData(s.copyWith(gradeLevels: updated));
    });

    try {
      final admin = SupabaseConfig.adminClient;
      final schoolId = await _getSchoolId(admin);
      await SchoolNiveauxScope.hideNiveaux(
        schoolId,
        ids: ids,
        codes: codes,
      );
      ref.invalidate(curriculumProvider);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  // ==================== SECTION CRUD ====================
  Future<void> addSection(SectionModel section) async {
    final previous = state.value;
    final tempId = 'temp_${DateTime.now().microsecondsSinceEpoch}';
    final optimistic = SectionModel(
      id: section.id.isNotEmpty ? section.id : tempId,
      name: section.name,
      code: section.code,
      description: section.description,
      isActive: true,
    );
    state.whenData((s) {
      state = AsyncData(s.copyWith(sections: [...s.sections, optimistic]));
    });
    try {
      final row = await SupabaseConfig.adminClient
          .from('sections')
          .insert(section.toJson())
          .select()
          .single();
      final saved = SectionModel.fromJson(Map<String, dynamic>.from(row));
      state.whenData((s) {
        final updated = s.sections
            .map((sec) => sec.id == optimistic.id ? saved : sec)
            .toList();
        state = AsyncData(s.copyWith(sections: updated));
      });
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> updateSection(String id, SectionModel section) async {
    final previous = state.value;
    state.whenData((s) {
      final updated = s.sections.map((sec) => sec.id == id ? section : sec).toList();
      state = AsyncData(s.copyWith(sections: updated));
    });

    try {
      await SupabaseConfig.adminClient
          .from('sections')
          .update(section.toJson())
          .eq('id', id);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> deleteSection(String id) => deleteSections([id]);

  Future<void> deleteSections(List<String> ids) async {
    if (ids.isEmpty) return;
    final previous = state.value;
    final idSet = ids.toSet();
    state.whenData((s) {
      final updated = s.sections.where((sec) => !idSet.contains(sec.id)).toList();
      state = AsyncData(s.copyWith(sections: updated));
    });

    try {
      await SupabaseConfig.adminClient
          .from('sections')
          .update({'is_active': false})
          .inFilter('id', ids);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  // ==================== NIVEAU-SECTION MAPPING ====================
  Future<void> assignSectionToGrade(String gradeId, String sectionId) async {
    await SupabaseConfig.adminClient.from('niveau_sections').insert({
      'niveau_id': gradeId,
      'section_id': sectionId,
    });
    state = AsyncData(await _load());
  }

  Future<void> removeSectionFromGrade(String gradeId, String sectionId) async {
    final previous = state.value;
    state.whenData((s) {
      final updatedGrades = s.gradeLevels.map((g) {
        if (g.id == gradeId) {
          final updatedSecs = g.sections.where((sec) => sec.id != sectionId).toList();
          return g.copyWith(sections: updatedSecs);
        }
        return g;
      }).toList();
      state = AsyncData(s.copyWith(gradeLevels: updatedGrades));
    });

    try {
      await SupabaseConfig.adminClient
          .from('niveau_sections')
          .delete()
          .eq('niveau_id', gradeId)
          .eq('section_id', sectionId);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  // ==================== EXAM TYPE CRUD ====================
  Future<void> addExamType(ExamTypeModel examType) async {
    final previous = state.value;
    final tempId = 'temp_${DateTime.now().microsecondsSinceEpoch}';
    final optimistic = ExamTypeModel(
      id: examType.id.isNotEmpty ? examType.id : tempId,
      name: examType.name,
      code: examType.code,
      description: examType.description,
      isActive: true,
    );
    state.whenData((s) {
      state = AsyncData(s.copyWith(examTypes: [...s.examTypes, optimistic]));
    });
    try {
      final admin = SupabaseConfig.adminClient;
      final payload = examType.toJson();
      if (payload['school_id'] == null || payload['school_id'].toString().isEmpty) {
        final schoolId = await _getSchoolId(admin);
        if (schoolId == null || schoolId.isEmpty) {
          throw Exception('Établissement introuvable');
        }
        payload['school_id'] = schoolId;
      }
      final row = await admin.from('exam_types').insert(payload).select().single();
      final saved = ExamTypeModel.fromJson(Map<String, dynamic>.from(row));
      state.whenData((s) {
        final updated = s.examTypes
            .map((e) => e.id == optimistic.id ? saved : e)
            .toList();
        state = AsyncData(s.copyWith(examTypes: updated));
      });
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> updateExamType(String id, ExamTypeModel examType) async {
    final previous = state.value;
    state.whenData((s) {
      final updated = s.examTypes.map((e) => e.id == id ? examType : e).toList();
      state = AsyncData(s.copyWith(examTypes: updated));
    });

    try {
      final admin = SupabaseConfig.adminClient;
      final schoolId = await _getSchoolId(admin);
      if (schoolId == null || schoolId.isEmpty) {
        throw Exception('Établissement introuvable');
      }
      final payload = examType.toJson()..['school_id'] = schoolId;
      await admin
          .from('exam_types')
          .update(payload)
          .eq('id', id)
          .eq('school_id', schoolId);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> deleteExamType(String id) => deleteExamTypes([id]);

  Future<void> deleteExamTypes(List<String> ids) async {
    if (ids.isEmpty) return;
    final previous = state.value;
    final idSet = ids.toSet();
    state.whenData((s) {
      final updated = s.examTypes.where((e) => !idSet.contains(e.id)).toList();
      state = AsyncData(s.copyWith(examTypes: updated));
    });

    try {
      final admin = SupabaseConfig.adminClient;
      final schoolId = await _getSchoolId(admin);
      if (schoolId == null || schoolId.isEmpty) {
        throw Exception('Établissement introuvable');
      }
      await admin
          .from('exam_types')
          .update({'is_active': false})
          .inFilter('id', ids)
          .eq('school_id', schoolId);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  // ==================== CLASS CRUD ====================
  Future<void> addClass({
    required String name,
    required String gradeLevelId,
    String? sectionId,
  }) async {
    final previous = state.value;
    final trimmedName = name.trim();
    final tempId = 'temp_${DateTime.now().microsecondsSinceEpoch}';
    state.whenData((s) {
      final updatedGrades = s.gradeLevels.map((g) {
        if (g.id != gradeLevelId) return g;
        final secName = s.sections
            .where((sec) => sec.id == sectionId)
            .map((sec) => sec.name)
            .firstOrNull;
        final optimisticClass = ClassSummary(
          id: tempId,
          name: trimmedName,
          sectionId: sectionId,
          sectionName: secName,
        );
        return g.copyWith(classes: [...g.classes, optimisticClass]);
      }).toList();
      state = AsyncData(s.copyWith(gradeLevels: updatedGrades));
    });
    try {
      final supabase = SupabaseConfig.adminClient;
      final schoolId = await _getSchoolId(supabase);
      if (schoolId == null) throw Exception('Établissement introuvable');

      await ClassNameHelper.ensureUniqueInSchool(
        supabase,
        schoolId: schoolId,
        name: trimmedName,
      );

      await supabase.from('classes').insert({
        'school_id': schoolId,
        'name': trimmedName,
        'niveau_id': gradeLevelId,
        'section_id': sectionId,
      });
      ref.invalidate(curriculumProvider);
      state = AsyncData(await _load());
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> updateClass(String id, {String? name, String? sectionId}) async {
    final previous = state.value;
    final trimmedName = name?.trim();
    state.whenData((s) {
      final updatedGrades = s.gradeLevels.map((g) {
        final updatedClasses = g.classes.map((c) {
          if (c.id != id) return c;
          return ClassSummary(
            id: c.id,
            name: trimmedName ?? c.name,
            sectionId: sectionId ?? c.sectionId,
            sectionName: c.sectionName,
            studentCount: c.studentCount,
          );
        }).toList();
        return g.copyWith(classes: updatedClasses);
      }).toList();
      state = AsyncData(s.copyWith(gradeLevels: updatedGrades));
    });
    try {
      final admin = SupabaseConfig.adminClient;
      final schoolId = await _getSchoolId(admin);
      if (schoolId == null || schoolId.isEmpty) {
        throw Exception('Établissement introuvable');
      }
      final data = <String, dynamic>{};
      if (trimmedName != null) {
        if (trimmedName.isNotEmpty) {
          await ClassNameHelper.ensureUniqueInSchool(
            admin,
            schoolId: schoolId,
            name: trimmedName,
            excludeClassId: id,
          );
        }
        data['name'] = trimmedName;
      }
      if (sectionId != null) data['section_id'] = sectionId;

      if (data.isNotEmpty) {
        await admin
            .from('classes')
            .update(data)
            .eq('id', id)
            .eq('school_id', schoolId);
      }
      state = AsyncData(await _load());
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> deleteClass(String id) async {
    final previous = state.value;
    state.whenData((s) {
      final updatedGrades = s.gradeLevels.map((g) {
        final updatedClasses = g.classes.where((c) => c.id != id).toList();
        return g.copyWith(classes: updatedClasses);
      }).toList();
      state = AsyncData(s.copyWith(gradeLevels: updatedGrades));
    });

    try {
      final admin = SupabaseConfig.adminClient;
      final schoolId = await _getSchoolId(admin);
      if (schoolId == null || schoolId.isEmpty) {
        throw Exception('Établissement introuvable');
      }
      await admin
          .from('classes')
          .delete()
          .eq('id', id)
          .eq('school_id', schoolId);
      ref.invalidate(curriculumProvider);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }
}
