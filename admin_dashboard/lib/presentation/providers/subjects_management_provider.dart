import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/config/supabase_config.dart';
import '../../core/config/school_context.dart';
import '../../core/utils/niveau_helper.dart';
import '../../core/utils/school_niveaux_scope.dart';
import '../../data/services/user_management_service.dart';
import '../../data/models/academic_models.dart';
import '../../data/models/school_models.dart';
import '../../data/models/tunisian_coefficients.dart';
import '../../data/models/grading_config_model.dart';
import '../../data/models/teacher_assignment_model.dart';
import '../../data/models/user_model.dart';
import '../../data/models/class_model.dart';
import 'auth_provider.dart';

// ==================== STATE ====================
class SubjectsManagementState {
  final List<SubjectModel> subjects;
  final List<SubjectAssignmentModel> assignments;
  final List<GradeLevelModel> gradeLevels;
  final List<SectionModel> sections;
  final List<SemesterModel> semesters;
  final List<ExamTypeModel> examTypes;
  final List<TeacherAssignmentModel> teacherAssignments;
  final List<UserModel> teachers;
  final List<ClassModel> classes;
  final String searchQuery;
  final String? filterGradeId;
  final String? filterSectionId;
  final String teacherSearchQuery;
  final String? filterTeacherSubjectId;
  final String? filterTeacherNiveauId;
  final String? filterTeacherClassId;

  SubjectsManagementState({
    this.subjects = const [],
    this.assignments = const [],
    this.gradeLevels = const [],
    this.sections = const [],
    this.semesters = const [],
    this.examTypes = const [],
    this.teacherAssignments = const [],
    this.teachers = const [],
    this.classes = const [],
    this.searchQuery = '',
    this.filterGradeId,
    this.filterSectionId,
    this.teacherSearchQuery = '',
    this.filterTeacherSubjectId,
    this.filterTeacherNiveauId,
    this.filterTeacherClassId,
  });

  List<SubjectModel> get filteredSubjects {
    var result = subjects;
    if (searchQuery.isNotEmpty) {
      final query = searchQuery.trim().toLowerCase();
      result = result.where((s) {
        // Search in subject name and code
        if (s.name.toLowerCase().contains(query) ||
            (s.code?.toLowerCase().contains(query) ?? false)) {
          return true;
        }
        // Search in category
        if (s.category?.toLowerCase().contains(query) ?? false) {
          return true;
        }
        // Search in Arabic name
        if (s.nameAr?.toLowerCase().contains(query) ?? false) {
          return true;
        }
        // Search in assignments - grade levels that use this subject
        final subjectAssignments = assignments.where(
          (a) => a.subjectId == s.id,
        );
        for (final assignment in subjectAssignments) {
          if (assignment.gradeLevelName?.toLowerCase().contains(query) ??
              false) {
            return true;
          }
          if (assignment.sectionName?.toLowerCase().contains(query) ?? false) {
            return true;
          }
          if (assignment.coefficient.toString().contains(query)) {
            return true;
          }
        }
        return false;
      }).toList();
    }
    return result;
  }

  List<SubjectAssignmentModel> get filteredAssignments {
    var result = assignments;
    if (filterGradeId != null) {
      result = result.where((a) => a.gradeLevelId == filterGradeId).toList();
    }
    if (filterSectionId != null) {
      result = result.where((a) => a.sectionId == filterSectionId).toList();
    }
    if (searchQuery.isNotEmpty) {
      final query = searchQuery.trim().toLowerCase();
      result = result
          .where(
            (a) =>
                (a.subjectName?.toLowerCase().contains(query) ?? false) ||
                (a.subjectCode?.toLowerCase().contains(query) ?? false) ||
                (a.gradeLevelName?.toLowerCase().contains(query) ?? false) ||
                (a.sectionName?.toLowerCase().contains(query) ?? false) ||
                a.coefficient.toString().contains(query) ||
                a.weeklyHours.toString().contains(query),
          )
          .toList();
    }
    return result;
  }

  // Get assignments grouped by grade level
  Map<String, List<SubjectAssignmentModel>> get assignmentsByGrade {
    final map = <String, List<SubjectAssignmentModel>>{};
    for (final a in filteredAssignments) {
      final key = a.gradeLevelName ?? 'Non assigné';
      map.putIfAbsent(key, () => []).add(a);
    }
    return map;
  }

  // Get teachers grouped with their assignments
  List<TeacherWithAssignments> get teachersWithAssignments {
    var filtered = teacherAssignments;
    if (teacherSearchQuery.isNotEmpty) {
      final query = teacherSearchQuery.trim().toLowerCase();
      filtered = filtered.where((a) {
        return (a.teacherName?.toLowerCase().contains(query) ?? false) ||
            (a.teacherEmail?.toLowerCase().contains(query) ?? false) ||
            (a.subjectName?.toLowerCase().contains(query) ?? false) ||
            (a.niveauName?.toLowerCase().contains(query) ?? false) ||
            (a.className?.toLowerCase().contains(query) ?? false);
      }).toList();
    }
    if (filterTeacherSubjectId != null) {
      filtered = filtered
          .where((a) => a.subjectId == filterTeacherSubjectId)
          .toList();
    }
    if (filterTeacherNiveauId != null) {
      filtered = filtered
          .where((a) => a.niveauId == filterTeacherNiveauId)
          .toList();
    }
    if (filterTeacherClassId != null) {
      filtered = filtered
          .where((a) => a.classId == filterTeacherClassId)
          .toList();
    }
    return TeacherWithAssignments.groupByTeacher(filtered);
  }

  // Get sections for a specific grade level
  List<SectionModel> sectionsForGrade(String? gradeId) {
    if (gradeId == null) return sections;

    // Check if this grade level has any assignments with sections
    final gradeAssignments = assignments
        .where((a) => a.gradeLevelId == gradeId && a.sectionId != null)
        .toList();

    if (gradeAssignments.isEmpty) return [];

    // Return sections that are used by this grade level
    final sectionIds = gradeAssignments.map((a) => a.sectionId).toSet();
    return sections.where((s) => sectionIds.contains(s.id)).toList();
  }

  SubjectsManagementState copyWith({
    List<SubjectModel>? subjects,
    List<SubjectAssignmentModel>? assignments,
    List<GradeLevelModel>? gradeLevels,
    List<SectionModel>? sections,
    List<SemesterModel>? semesters,
    List<ExamTypeModel>? examTypes,
    List<TeacherAssignmentModel>? teacherAssignments,
    List<UserModel>? teachers,
    List<ClassModel>? classes,
    String? searchQuery,
    String? filterGradeId,
    String? filterSectionId,
    String? teacherSearchQuery,
    String? filterTeacherSubjectId,
    String? filterTeacherNiveauId,
    String? filterTeacherClassId,
    bool clearGradeFilter = false,
    bool clearSectionFilter = false,
    bool clearTeacherSubjectFilter = false,
    bool clearTeacherNiveauFilter = false,
    bool clearTeacherClassFilter = false,
  }) => SubjectsManagementState(
    subjects: subjects ?? this.subjects,
    assignments: assignments ?? this.assignments,
    gradeLevels: gradeLevels ?? this.gradeLevels,
    sections: sections ?? this.sections,
    semesters: semesters ?? this.semesters,
    examTypes: examTypes ?? this.examTypes,
    teacherAssignments: teacherAssignments ?? this.teacherAssignments,
    teachers: teachers ?? this.teachers,
    classes: classes ?? this.classes,
    searchQuery: searchQuery ?? this.searchQuery,
    filterGradeId: clearGradeFilter
        ? null
        : (filterGradeId ?? this.filterGradeId),
    filterSectionId: clearSectionFilter
        ? null
        : (filterSectionId ?? this.filterSectionId),
    teacherSearchQuery: teacherSearchQuery ?? this.teacherSearchQuery,
    filterTeacherSubjectId: clearTeacherSubjectFilter
        ? null
        : (filterTeacherSubjectId ?? this.filterTeacherSubjectId),
    filterTeacherNiveauId: clearTeacherNiveauFilter
        ? null
        : (filterTeacherNiveauId ?? this.filterTeacherNiveauId),
    filterTeacherClassId: clearTeacherClassFilter
        ? null
        : (filterTeacherClassId ?? this.filterTeacherClassId),
  );
}

// ==================== PROVIDER ====================
final subjectsManagementProvider =
    AsyncNotifierProvider<SubjectsManagementNotifier, SubjectsManagementState>(
      SubjectsManagementNotifier.new,
    );

class SubjectsManagementNotifier
    extends AsyncNotifier<SubjectsManagementState> {
  @override
  Future<SubjectsManagementState> build() async {
    final tenant = ref.watch(authTenantProvider);
    final schoolId = tenant.schoolId;
    if (!tenant.isAuthenticated || schoolId == null || schoolId.isEmpty) {
      return SubjectsManagementState();
    }
    return _load(schoolId);
  }

  Future<SubjectsManagementState> _load(String schoolId) async {
    final supabase = Supabase.instance.client;
    final adminClient = SupabaseConfig.adminClient;

    Future<List<dynamic>> safeList(Future<dynamic> future, String label) async {
      try {
        final res = await future;
        return (res as List?) ?? const [];
      } catch (e) {
        debugPrint('Error loading $label: $e');
        return const [];
      }
    }

    final signalFuture = SchoolNiveauxScope.loadSignal(adminClient, schoolId);
    final results = await Future.wait<List<dynamic>>([
      safeList(
        supabase
            .from('subjects')
            .select()
            .eq('school_id', schoolId)
            .eq('is_active', true)
            .order('name'),
        'subjects',
      ),
      safeList(
        supabase
            .from('curriculum')
            .select('''
              *,
              subjects:subject_id(id, name, code, name_ar, name_en, category),
              niveaux:niveau_id(id, name, code, cycle),
              sections:section_id(id, name, code)
            ''')
            .eq('school_id', schoolId)
            .eq('is_active', true)
            .order('coefficient', ascending: false),
        'curriculum',
      ),
      safeList(
        supabase
            .from('niveaux')
            .select('*, niveau_sections(*, sections(*))')
            .eq('is_active', true)
            .order('display_order'),
        'niveaux',
      ),
      safeList(
        supabase
            .from('sections')
            .select()
            .eq('is_active', true)
            .order('display_order'),
        'sections',
      ),
      safeList(
        supabase
            .from('semesters')
            .select()
            .eq('school_id', schoolId)
            .order('number'),
        'semesters',
      ),
      safeList(
        supabase
            .from('exam_types')
            .select()
            .eq('school_id', schoolId)
            .eq('is_active', true)
            .order('name'),
        'exam_types',
      ),
      safeList(
        adminClient
            .from('users')
            .select()
            .eq('school_id', schoolId)
            .eq('role', 'teacher')
            .order('full_name'),
        'teachers',
      ),
      safeList(
        supabase
            .from('classes')
            .select('''
              *,
              niveaux:niveau_id(id, name, code),
              sections:section_id(id, name, code)
            ''')
            .eq('school_id', schoolId)
            .eq('is_active', true)
            .order('name'),
        'classes',
      ),
      safeList(
        adminClient
            .from('teacher_assignments')
            .select('''
              *,
              users:teacher_id(id, full_name, email, phone),
              subjects:subject_id(id, name, code),
              niveaux:niveau_id(id, name, code),
              classes:class_id(id, name)
            ''')
            .eq('school_id', schoolId)
            .eq('is_active', true),
        'teacher_assignments',
      ),
    ]);
    final signal = await signalFuture;

    final rawGrades = results[2]
        .map((g) => Map<String, dynamic>.from(g as Map))
        .toList();
    final filteredGrades = rawGrades.where((g) {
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

    return SubjectsManagementState(
      subjects: results[0].map((s) => SubjectModel.fromJson(s)).toList(),
      assignments: results[1]
          .map((c) => SubjectAssignmentModel.fromCurriculumJson(c))
          .toList(),
      gradeLevels: filteredGrades.map((g) => GradeLevelModel.fromJson(g)).toList(),
      sections: results[3].map((s) => SectionModel.fromJson(s)).toList(),
      semesters: results[4].map((s) => SemesterModel.fromJson(s)).toList(),
      examTypes: results[5].map((e) => ExamTypeModel.fromJson(e)).toList(),
      teachers: results[6].map((t) => UserModel.fromJson(t)).toList(),
      classes: results[7].map((c) => ClassModel.fromJson(c)).toList(),
      teacherAssignments: results[8]
          .map((a) => TeacherAssignmentModel.fromJson(a))
          .toList(),
    );
  }

  Future<String> _getSchoolId() async {
    final tenant = ref.read(authTenantProvider);
    final schoolId = tenant.schoolId;
    if (!tenant.isAuthenticated || schoolId == null || schoolId.isEmpty) {
      throw Exception('Session ou établissement non disponible');
    }
    return schoolId;
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
  }

  void setSearch(String query) {
    state.whenData((s) {
      state = AsyncData(s.copyWith(searchQuery: query));
    });
  }

  void setTeacherSearch(String query) {
    state.whenData((s) {
      state = AsyncData(s.copyWith(teacherSearchQuery: query));
    });
  }

  void setTeacherSubjectFilter(String? subjectId) {
    state.whenData((s) {
      state = AsyncData(
        s.copyWith(
          filterTeacherSubjectId: subjectId,
          clearTeacherSubjectFilter: subjectId == null,
        ),
      );
    });
  }

  void setTeacherNiveauFilter(String? niveauId) {
    state.whenData((s) {
      state = AsyncData(
        s.copyWith(
          filterTeacherNiveauId: niveauId,
          clearTeacherNiveauFilter: niveauId == null,
          // Reset class filter when niveau changes
          clearTeacherClassFilter: true,
        ),
      );
    });
  }

  void setTeacherClassFilter(String? classId) {
    state.whenData((s) {
      state = AsyncData(
        s.copyWith(
          filterTeacherClassId: classId,
          clearTeacherClassFilter: classId == null,
        ),
      );
    });
  }

  void setGradeFilter(String? gradeId) {
    state.whenData((s) {
      state = AsyncData(
        s.copyWith(filterGradeId: gradeId, clearGradeFilter: gradeId == null),
      );
    });
  }

  void setSectionFilter(String? sectionId) {
    state.whenData((s) {
      state = AsyncData(
        s.copyWith(
          filterSectionId: sectionId,
          clearSectionFilter: sectionId == null,
        ),
      );
    });
  }

  // ==================== HELPER METHODS ====================

  /// Auto-generate subject code from name
  String generateSubjectCode(String name) {
    if (name.isEmpty) return '';

    // Remove accents and special characters
    final cleaned = name
        .replaceAll(RegExp(r'[éèê]', caseSensitive: false), 'e')
        .replaceAll(RegExp(r'[àâ]', caseSensitive: false), 'a')
        .replaceAll(RegExp(r'[ûù]', caseSensitive: false), 'u')
        .replaceAll(RegExp(r'[îï]', caseSensitive: false), 'i')
        .replaceAll(RegExp(r'[ôö]', caseSensitive: false), 'o')
        .replaceAll(RegExp(r"[']"), ' ')
        .replaceAll(RegExp(r'[^a-zA-Z0-9\s]'), '');

    // Split into words
    final words = cleaned
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();

    if (words.isEmpty) return '';

    // Generate code
    String code;
    if (words.length == 1) {
      // Single word: take first 3-4 letters
      code = words[0].substring(0, words[0].length > 4 ? 4 : words[0].length);
    } else {
      // Multiple words: take initials or first letters
      code = words.map((w) => w[0]).join();
    }

    return code.toUpperCase();
  }

  /// Get suggested subjects based on grade level and section
  List<SubjectCoefficient> getSuggestedSubjects(
    String? gradeLevelCode,
    String? sectionCode,
  ) {
    if (gradeLevelCode == null) return [];

    // Import from TunisianCoefficientTables
    final grade = gradeLevelCode.toLowerCase();

    // College (7ème, 8ème, 9ème)
    if (grade.contains('7') ||
        grade.contains('8') ||
        grade.contains('9') ||
        grade.contains('college')) {
      return TunisianCoefficientTables.collegeSubjects;
    }

    // Lycée 1ère année (Tronc commun)
    if (grade.contains('1') && !grade.contains('2') && !grade.contains('3')) {
      return TunisianCoefficientTables.lycee1Subjects;
    }

    // Lycée 2ème année - check section
    if (grade.contains('2') && sectionCode != null) {
      final section = sectionCode.toLowerCase();
      if (section.contains('math')) {
        return TunisianCoefficientTables.lycee2MathSubjects;
      }
      if (section.contains('sci') || section.contains('exp')) {
        return TunisianCoefficientTables.lycee2SciencesSubjects;
      }
      if (section.contains('tech')) {
        return TunisianCoefficientTables.lycee2TechSubjects;
      }
      if (section.contains('eco') || section.contains('gestion')) {
        return TunisianCoefficientTables.lycee2EcoSubjects;
      }
      if (section.contains('lettre')) {
        return TunisianCoefficientTables.lycee2LettresSubjects;
      }
    }

    // Default to lycee1 for other cases
    return TunisianCoefficientTables.lycee1Subjects;
  }

  /// Get weekly hours from timetable for a subject
  Future<double> getWeeklyHoursFromTimetable(
    String subjectId,
    String gradeId,
    String? sectionId,
  ) async {
    try {
      final supabase = Supabase.instance.client;
      final schoolId = await _getSchoolId();

      // Get timetable slots for this subject in classes of this school/grade/section
      var query = supabase
          .from('timetable_slots')
          .select('''
            *,
            subject_offerings!inner(
              school_id,
              subject_id,
              class_id,
              classes!inner(
                id,
                school_id,
                niveau_id,
                section_id
              )
            )
          ''')
          .eq('subject_offerings.school_id', schoolId)
          .eq('subject_offerings.classes.school_id', schoolId)
          .eq('subject_offerings.subject_id', subjectId)
          .eq('subject_offerings.classes.niveau_id', gradeId);

      if (sectionId != null) {
        query = query.eq('subject_offerings.classes.section_id', sectionId);
      }

      final response = await query;
      final slots = response as List;

      if (slots.isEmpty) return 0.0;

      // Calculate total hours per week
      double totalHours = 0.0;
      for (final slot in slots) {
        final startTime = slot['start_time'] as String?;
        final endTime = slot['end_time'] as String?;

        if (startTime != null && endTime != null) {
          // Parse time format "HH:MM"
          final start = _parseTime(startTime);
          final end = _parseTime(endTime);
          final duration = end - start;
          totalHours += duration;
        }
      }

      return totalHours;
    } catch (e) {
      debugPrint('Error getting weekly hours from timetable: $e');
      return 0.0;
    }
  }

  double _parseTime(String time) {
    final parts = time.split(':');
    if (parts.length != 2) return 0.0;
    final hours = int.tryParse(parts[0]) ?? 0;
    final minutes = int.tryParse(parts[1]) ?? 0;
    return hours + (minutes / 60.0);
  }

  // ==================== SUBJECT CRUD ====================
  Future<String?> addSubject(SubjectModel subject) async {
    final schoolId = await _getSchoolId();
    final res = await Supabase.instance.client
        .from('subjects')
        .upsert(
          subject.toJson()..['school_id'] = schoolId,
          onConflict: 'school_id,code',
        )
        .select('id')
        .maybeSingle();
    ref.invalidateSelf();
    return res?['id']?.toString();
  }

  Future<void> updateSubject(String id, SubjectModel subject) async {
    final schoolId = await _getSchoolId();
    await Supabase.instance.client
        .from('subjects')
        .update(subject.toJson()..['school_id'] = schoolId)
        .eq('id', id);
    ref.invalidateSelf();
  }

  /// Create or update a subject together with its curriculum (niveaux, sections,
  /// exam_types, coefficient) and authorized teacher assignments.
  Future<String> saveSubjectWithRelations({
    String? existingSubjectId,
    required SubjectModel subject,
    required Set<String> selectedNiveauIds,
    required Map<String, Set<String>> selectedSectionIdsByNiveau,
    required List<String> selectedExamCodes,
    required Set<String> selectedTeacherIds,
    required double coefficient,
    required bool coefficientModified,
  }) async {
    final supabase = Supabase.instance.client;
    final adminClient = SupabaseConfig.adminClient;
    final schoolId = await _getSchoolId();
    final payload = subject.toJson()..['school_id'] = schoolId;

    late final String subjectId;
    if (existingSubjectId == null || existingSubjectId.isEmpty) {
      final inserted = await supabase
          .from('subjects')
          .upsert(payload, onConflict: 'school_id,code')
          .select('id')
          .single();
      subjectId = inserted['id'].toString();
    } else {
      await supabase.from('subjects').update(payload).eq('id', existingSubjectId);
      subjectId = existingSubjectId;
    }

    // Build target (niveauId, sectionId) pairs respecting gradeLevel.hasSections
    final gradeLevels = state.value?.gradeLevels ?? const <GradeLevelModel>[];
    final levelById = {for (final g in gradeLevels) g.id: g};

    final targetPairs = <String, ({String niveauId, String? sectionId})>{};
    for (final niveauId in selectedNiveauIds) {
      final level = levelById[niveauId];
      if (level != null && level.hasSections) {
        final secIds = selectedSectionIdsByNiveau[niveauId] ?? const <String>{};
        for (final secId in secIds) {
          targetPairs['$niveauId|$secId'] = (niveauId: niveauId, sectionId: secId);
        }
      } else {
        targetPairs['$niveauId|'] = (niveauId: niveauId, sectionId: null);
      }
    }

    // Fetch existing curriculum rows (including inactive ones so we can reactivate cleanly)
    final existingCurrRows = await supabase
        .from('curriculum')
        .select('id, niveau_id, section_id, coefficient, weekly_hours, is_mandatory, is_active')
        .eq('school_id', schoolId)
        .eq('subject_id', subjectId);

    final existingByKey = <String, Map<String, dynamic>>{};
    for (final row in (existingCurrRows as List)) {
      final map = Map<String, dynamic>.from(row as Map);
      final nId = map['niveau_id']?.toString() ?? '';
      final sId = map['section_id']?.toString() ?? '';
      existingByKey['$nId|$sId'] = map;
    }

    // Deactivate curriculum rows that were unchecked
    for (final entry in existingByKey.entries) {
      if (!targetPairs.containsKey(entry.key) && entry.value['is_active'] != false) {
        await supabase
            .from('curriculum')
            .update({'is_active': false})
            .eq('id', entry.value['id']);
      }
    }

    // Upsert / reactivate / update exam_types for each selected (niveau, section)
    for (final entry in targetPairs.entries) {
      final existingRow = existingByKey[entry.key];
      if (existingRow != null) {
        final updates = <String, dynamic>{
          'is_active': true,
          'exam_types': selectedExamCodes,
          if (coefficientModified) 'coefficient': coefficient,
        };
        await supabase
            .from('curriculum')
            .update(updates)
            .eq('id', existingRow['id']);
      } else {
        await supabase.from('curriculum').insert({
          'school_id': schoolId,
          'niveau_id': entry.value.niveauId,
          'section_id': entry.value.sectionId,
          'subject_id': subjectId,
          'coefficient': coefficient,
          'weekly_hours': 0,
          'exam_types': selectedExamCodes,
          'is_mandatory': true,
          'is_active': true,
        });
      }
    }

    // Sync authorized teachers without clobbering existing niveau/class assignments
    final existingTeacherRows = await adminClient
        .from('teacher_assignments')
        .select('id, teacher_id, is_active')
        .eq('school_id', schoolId)
        .eq('subject_id', subjectId);

    final activeTeacherIds = <String>{};
    for (final row in (existingTeacherRows as List)) {
      final m = row as Map;
      if (m['is_active'] != false && m['teacher_id'] != null) {
        activeTeacherIds.add(m['teacher_id'].toString());
      }
    }

    final toRemove = activeTeacherIds.difference(selectedTeacherIds);
    for (final tId in toRemove) {
      await adminClient
          .from('teacher_assignments')
          .update({'is_active': false})
          .eq('school_id', schoolId)
          .eq('subject_id', subjectId)
          .eq('teacher_id', tId);
    }

    final toAdd = selectedTeacherIds.difference(activeTeacherIds);
    for (final tId in toAdd) {
      try {
        await adminClient.from('teacher_assignments').insert({
          'school_id': schoolId,
          'teacher_id': tId,
          'subject_id': subjectId,
          'is_active': true,
        });
      } catch (e) {
        debugPrint('Teacher assignment insert skipped ($tId): $e');
      }
    }

    try {
      await supabase.rpc(
        'sync_curriculum_exam_types_to_offerings',
        params: {'p_school_id': schoolId, 'p_subject_id': subjectId},
      );
    } catch (e) {
      debugPrint('Curriculum offering/exam sync note: $e');
    }

    ref.invalidateSelf();
    return subjectId;
  }

  Future<void> deleteSubject(String id) async {
    final previous = state.value;
    state.whenData((s) {
      final updated = s.subjects.where((sub) => sub.id != id).toList();
      state = AsyncData(s.copyWith(subjects: updated));
    });

    try {
      final schoolId = await _getSchoolId();
      await Supabase.instance.client
          .from('subjects')
          .delete()
          .eq('id', id)
          .eq('school_id', schoolId);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  // ==================== CURRICULUM CRUD (replacing subject_assignments) ====================
  Future<void> addAssignment(SubjectAssignmentModel assignment) async {
    final schoolId = await _getSchoolId();
    await Supabase.instance.client
        .from('curriculum')
        .upsert(
          assignment.toCurriculumJson()..['school_id'] = schoolId,
          onConflict: 'school_id,niveau_id,section_key,subject_id',
        );
    try {
      await Supabase.instance.client.rpc(
        'sync_curriculum_exam_types_to_offerings',
        params: {
          'p_school_id': schoolId,
          'p_subject_id': assignment.subjectId,
          'p_niveau_id': assignment.gradeLevelId,
        },
      );
    } catch (e) {
      debugPrint('Curriculum assignment sync note: $e');
    }
    ref.invalidateSelf();
  }

  Future<void> updateAssignment(
    String id,
    SubjectAssignmentModel assignment, {
    bool includeEmptyExamTypes = false,
  }) async {
    final schoolId = await _getSchoolId();
    await Supabase.instance.client
        .from('curriculum')
        .update(
          assignment.toCurriculumJson(
            includeEmptyExamTypes: includeEmptyExamTypes,
          )..['school_id'] = schoolId,
        )
        .eq('id', id)
        .eq('school_id', schoolId);
    try {
      await Supabase.instance.client.rpc(
        'sync_curriculum_exam_types_to_offerings',
        params: {
          'p_school_id': schoolId,
          'p_subject_id': assignment.subjectId,
          'p_niveau_id': assignment.gradeLevelId,
        },
      );
    } catch (e) {
      debugPrint('Curriculum assignment update sync note: $e');
    }
    ref.invalidateSelf();
  }

  Future<void> deleteAssignment(String id) => bulkDeleteAssignments([id]);

  Future<void> bulkDeleteAssignments(List<String> ids) async {
    if (ids.isEmpty) return;
    final previous = state.value;
    final idSet = ids.toSet();
    state.whenData((s) {
      final updated = s.assignments.where((a) => !idSet.contains(a.id)).toList();
      state = AsyncData(s.copyWith(assignments: updated));
    });

    try {
      final schoolId = await _getSchoolId();
      await Supabase.instance.client
          .from('curriculum')
          .update({'is_active': false})
          .inFilter('id', ids)
          .eq('school_id', schoolId);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  // ==================== EXAM CONFIG CRUD ====================
  Future<void> addExamConfig(SubjectExamConfig config) async {
    final schoolId = await _getSchoolId();
    await Supabase.instance.client
        .from('subject_exam_config')
        .insert(config.toJson()..['school_id'] = schoolId);
    ref.invalidateSelf();
  }

  Future<void> updateExamConfig(String id, SubjectExamConfig config) async {
    final schoolId = await _getSchoolId();
    await Supabase.instance.client
        .from('subject_exam_config')
        .update(config.toJson()..['school_id'] = schoolId)
        .eq('id', id)
        .eq('school_id', schoolId);
    ref.invalidateSelf();
  }

  Future<void> deleteExamConfig(String id) async {
    final schoolId = await _getSchoolId();
    await Supabase.instance.client
        .from('subject_exam_config')
        .delete()
        .eq('id', id)
        .eq('school_id', schoolId);
    ref.invalidateSelf();
  }

  // ==================== CREATE TEACHER ====================

  /// Create a new teacher user (role='teacher') and return their id
  Future<String> createTeacher({
    required String fullName,
    String? email,
    String? phone,
    List<String> subjectIds = const [],
  }) async {
    final schoolId = await _getSchoolId();

    // Auto-generate email if not provided
    final effectiveEmail = email ?? '${fullName.toLowerCase().replaceAll(' ', '.').replaceAll(RegExp(r'[^a-z0-9.]'), '')}.${DateTime.now().millisecondsSinceEpoch}@auto.school';

    // Auto-generate password
    final password = '${fullName.split(' ').first.toLowerCase()}${DateTime.now().millisecondsSinceEpoch % 10000}';

    // Create teacher securely through Edge Function
    final createResult = await UserManagementService.createUser(
      email: effectiveEmail,
      password: password,
      fullName: fullName,
      role: 'teacher',
      phone: phone,
      schoolId: schoolId,
    );

    final userId = (createResult['user'] as Map)['id'] as String;

    final cleanSubjectIds = subjectIds.where((id) => id.isNotEmpty).toSet().toList();
    if (cleanSubjectIds.isNotEmpty) {
      await Supabase.instance.client.from('teacher_assignments').insert([
        for (final subjectId in cleanSubjectIds)
          {
            'school_id': schoolId,
            'teacher_id': userId,
            'subject_id': subjectId,
            'is_active': true,
          },
      ]);
    }

    ref.invalidateSelf();
    return userId;
  }

  // ==================== TEACHER ASSIGNMENT CRUD ====================

  /// Add a teacher assignment (teacher -> subject, optionally with niveau and class)
  Future<void> addTeacherAssignment(TeacherAssignmentModel assignment) async {
    final schoolId = await _getSchoolId();
    await Supabase.instance.client
        .from('teacher_assignments')
        .insert(assignment.toJson()..['school_id'] = schoolId);
    ref.invalidateSelf();
  }

  /// Add multiple teacher assignments at once (single subject, multiple niveaux/classes)
  Future<void> addTeacherAssignmentsBulk({
    required String teacherId,
    required String subjectId,
    required List<String> niveauIds,
    required List<String> classIds,
  }) async {
    await addTeacherAssignmentsMultiSubjectBulk(
      teacherId: teacherId,
      subjectIds: [subjectId],
      niveauIds: niveauIds,
      classIds: classIds,
    );
  }

  /// Add teacher assignments across multiple subjects and optional niveaux/classes.
  Future<void> addTeacherAssignmentsMultiSubjectBulk({
    required String teacherId,
    required List<String> subjectIds,
    required List<String> niveauIds,
    required List<String> classIds,
  }) async {
    final cleanSubjectIds = subjectIds.where((id) => id.isNotEmpty).toSet().toList();
    if (cleanSubjectIds.isEmpty) return;

    final schoolId = await _getSchoolId();
    final supabase = Supabase.instance.client;
    final rows = <Map<String, dynamic>>[];

    for (final subjectId in cleanSubjectIds) {
      if (niveauIds.isEmpty && classIds.isEmpty) {
        rows.add({
          'school_id': schoolId,
          'teacher_id': teacherId,
          'subject_id': subjectId,
        });
      } else if (classIds.isEmpty) {
        for (final niveauId in niveauIds) {
          rows.add({
            'school_id': schoolId,
            'teacher_id': teacherId,
            'subject_id': subjectId,
            'niveau_id': niveauId,
          });
        }
      } else {
        for (final classId in classIds) {
          rows.add({
            'school_id': schoolId,
            'teacher_id': teacherId,
            'subject_id': subjectId,
            'class_id': classId,
          });
        }
      }
    }

    if (rows.isNotEmpty) {
      for (final row in rows) {
        try {
          await supabase.from('teacher_assignments').insert(row);
        } catch (e) {
          debugPrint('Duplicate or error inserting teacher assignment: $e');
        }
      }
    }
    ref.invalidateSelf();
  }

  /// Delete a teacher assignment
  Future<void> deleteTeacherAssignment(String id) async {
    final previous = state.value;
    state.whenData((s) {
      final updated = s.teacherAssignments.where((ta) => ta.id != id).toList();
      state = AsyncData(s.copyWith(teacherAssignments: updated));
    });

    try {
      final schoolId = await _getSchoolId();
      await Supabase.instance.client
          .from('teacher_assignments')
          .delete()
          .eq('id', id)
          .eq('school_id', schoolId);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  /// Delete all assignments for a teacher
  Future<void> deleteAllTeacherAssignments(String teacherId) async {
    final previous = state.value;
    state.whenData((s) {
      final updated = s.teacherAssignments.where((ta) => ta.teacherId != teacherId).toList();
      state = AsyncData(s.copyWith(teacherAssignments: updated));
    });

    try {
      final schoolId = await _getSchoolId();
      await Supabase.instance.client
          .from('teacher_assignments')
          .delete()
          .eq('teacher_id', teacherId)
          .eq('school_id', schoolId);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  /// Remove specific subject from a teacher
  Future<void> removeTeacherSubject(String teacherId, String subjectId) async {
    final previous = state.value;
    state.whenData((s) {
      final updated = s.teacherAssignments
          .where((ta) => !(ta.teacherId == teacherId && ta.subjectId == subjectId))
          .toList();
      state = AsyncData(s.copyWith(teacherAssignments: updated));
    });

    try {
      final schoolId = await _getSchoolId();
      await Supabase.instance.client
          .from('teacher_assignments')
          .delete()
          .eq('teacher_id', teacherId)
          .eq('subject_id', subjectId)
          .eq('school_id', schoolId);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }
}
