import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/grade_model.dart';
import '../services/offline_cache_service.dart';
import '../../core/services/connectivity_service.dart';

/// Repository for student results/grades
class StudentResultsRepository {
  final SupabaseClient _client;

  StudentResultsRepository(this._client);

  /// Get current student's enrollment info
  Future<Map<String, dynamic>?> getCurrentEnrollment() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null || userId.isEmpty) return null;
    final schoolId = OfflineCacheService.instance.activeSchoolId ?? '';
    final cacheKey = 'cached_results_enrollment_${schoolId}_$userId';

    if (ConnectivityService.instance.isOffline) {
      final cached = OfflineCacheService.instance.getMap(cacheKey);
      if (cached != null) return cached;
    }

    try {
      final response = await _client
          .from('enrollments')
          .select('''
            id,
            user_id,
            student_code,
            is_active,
            academic_year_id,
            class_id,
            group_id,
            academic_years (
              id,
              name,
              is_current
            ),
            classes (
              id,
              name,
              school_id,
              niveau_id,
              section_id,
              niveaux (
                id,
                name,
                code
              ),
              sections (
                id,
                name,
                code
              )
            )
          ''')
          .eq('user_id', userId)
          .eq('is_active', true)
          .order('created_at', ascending: false)
          .limit(1)
          .maybeSingle()
          .timeout(const Duration(seconds: 4));

      if (response != null) {
        final resSchoolId = (response['classes'] as Map?)?['school_id']?.toString() ?? schoolId;
        await OfflineCacheService.instance.setJson(
          cacheKey,
          response,
          userId: userId,
          schoolId: resSchoolId.isNotEmpty ? resSchoolId : null,
        );
        ConnectivityService.instance.reportNetworkSuccess();
        return response;
      }
    } catch (e) {
      ConnectivityService.instance.reportNetworkError(e);
      // Fallback with simpler query
      try {
        final response = await _client
            .from('enrollments')
            .select('*, academic_years(*), classes(*)')
            .eq('user_id', userId)
            .eq('is_active', true)
            .order('created_at', ascending: false)
            .limit(1)
            .maybeSingle()
            .timeout(const Duration(seconds: 4));
        if (response != null) {
          await OfflineCacheService.instance.setJson(
            cacheKey,
            response,
            userId: userId,
            schoolId: schoolId.isNotEmpty ? schoolId : null,
          );
          ConnectivityService.instance.reportNetworkSuccess();
          return response;
        }
      } catch (e2) {
        ConnectivityService.instance.reportNetworkError(e2);
      }
    }

    // Offline / error fallback strictly for current userId
    final cached = OfflineCacheService.instance.getMap(cacheKey);
    if (cached != null) return cached;
    return null;
  }

  /// Get semesters for the current academic year
  Future<List<Map<String, dynamic>>> getSemesters(String academicYearId) async {
    final schoolId = OfflineCacheService.instance.activeSchoolId ?? '';
    final cacheKey = 'cached_semesters_${schoolId}_$academicYearId';
    try {
      var query = _client
          .from('semesters')
          .select()
          .eq('academic_year_id', academicYearId);
      if (schoolId.isNotEmpty) {
        query = query.eq('school_id', schoolId);
      }
      final response = await query
          .order('number')
          .timeout(const Duration(seconds: 5));
      final list = List<Map<String, dynamic>>.from(response);
      await OfflineCacheService.instance.setJson(
        cacheKey,
        list,
        schoolId: schoolId.isNotEmpty ? schoolId : null,
      );
      ConnectivityService.instance.reportNetworkSuccess();
      return list;
    } catch (e) {
      ConnectivityService.instance.reportNetworkError(e);
      final cached = OfflineCacheService.instance.getListOfMaps(cacheKey);
      if (cached != null) return cached;
      return [];
    }
  }

  /// Get student's grades for a semester
  Future<List<SubjectGradesSummary>> getStudentGrades({
    required String enrollmentId,
    required String semesterId,
    int? semesterNumber,
  }) async {
    final userId = _client.auth.currentUser?.id ?? OfflineCacheService.instance.activeUserId ?? '';
    final schoolId = OfflineCacheService.instance.activeSchoolId ?? '';
    if (userId.isEmpty || enrollmentId.isEmpty) return [];

    final cacheKey = 'cached_grades_v2_${userId}_${schoolId}_${enrollmentId}_$semesterId';
    final semCacheKey = semesterNumber != null
        ? 'cached_grades_v2_sem_${userId}_${enrollmentId}_$semesterNumber'
        : null;

    List<SubjectGradesSummary>? getCachedGrades() {
      final cached = OfflineCacheService.instance.getListOfMaps(cacheKey)
          ?? (semCacheKey != null ? OfflineCacheService.instance.getListOfMaps(semCacheKey) : null);
      if (cached != null && cached.isNotEmpty) {
        try {
          return cached.map((m) => SubjectGradesSummary.fromJson(m)).toList();
        } catch (_) {}
      }
      return null;
    }

    if (ConnectivityService.instance.isOffline) {
      final cachedList = getCachedGrades();
      if (cachedList != null && cachedList.isNotEmpty) return cachedList;
    }

    try {
      // Get all subject assignments for the student's grade level and section
      final enrollment = await _client
        .from('enrollments')
        .select('''
          class_id,
          classes (
            niveau_id,
            section_id
          )
        ''')
        .eq('id', enrollmentId)
        .single()
        .timeout(const Duration(seconds: 4));

    final classData = enrollment['classes'] as Map<String, dynamic>?;
    final gradeLevelId = classData?['niveau_id'] ?? classData?['grade_level_id'];
    final sectionId = classData?['section_id'];

    // 1. Resolve sibling semester IDs strictly within the same school_id
    final Set<String> targetSemesterIds = {semesterId};
    String resolvedSchoolId = schoolId;
    try {
      final semRow = await _client
          .from('semesters')
          .select('number, school_id')
          .eq('id', semesterId)
          .maybeSingle()
          .timeout(const Duration(seconds: 5));
      final semNumber = semRow?['number'] as int?;
      final semSchoolId = semRow?['school_id']?.toString() ?? schoolId;
      if (semSchoolId.isNotEmpty) {
        resolvedSchoolId = semSchoolId;
      }
      if (semNumber != null && semSchoolId.isNotEmpty) {
        final matchingRows = await _client
            .from('semesters')
            .select('id')
            .eq('school_id', semSchoolId)
            .eq('number', semNumber)
            .timeout(const Duration(seconds: 5));
        for (final r in (matchingRows as List)) {
          final id = r['id']?.toString();
          if (id != null && id.isNotEmpty) {
            targetSemesterIds.add(id);
          }
        }
      }
    } catch (_) {}

    final examTypeLookup = await _loadExamTypeLookup(resolvedSchoolId);

    // Load active curriculum exam_types per subject so newly configured subjects
    // always show their exam types even if grade_components weren't populated yet.
    final Map<String, List<String>> curriculumExamCodesBySubjectId = {};
    if (resolvedSchoolId.isNotEmpty && gradeLevelId != null) {
      try {
        final curRows = await _client
            .from('curriculum')
            .select('subject_id, section_id, exam_types')
            .eq('school_id', resolvedSchoolId)
            .eq('niveau_id', gradeLevelId)
            .eq('is_active', true)
            .timeout(const Duration(seconds: 4));
        for (final row in (curRows as List)) {
          final rowSection = row['section_id']?.toString();
          if (rowSection != null &&
              rowSection.isNotEmpty &&
              sectionId != null &&
              rowSection != sectionId.toString()) {
            continue;
          }
          final sid = row['subject_id']?.toString();
          if (sid == null || sid.isEmpty) continue;
          final rawCodes = row['exam_types'];
          if (rawCodes is List && rawCodes.isNotEmpty) {
            final codes = rawCodes
                .map((e) => e.toString().trim())
                .where((s) => s.isNotEmpty)
                .toList();
            if (codes.isNotEmpty &&
                (rowSection == sectionId?.toString() ||
                    !curriculumExamCodesBySubjectId.containsKey(sid))) {
              curriculumExamCodesBySubjectId[sid] = codes;
            }
          }
        }
      } catch (_) {}
    }

    // 2. Get all grades for this enrollment first so we know which offerings have grades
    final grades = await _client
        .from('grades')
        .select('''
          id,
          subject_offering_id,
          component_id,
          grade_value,
          status
        ''')
        .eq('enrollment_id', enrollmentId)
        .timeout(const Duration(seconds: 5));

    final Set<String> gradedOfferingIds = (grades as List)
        .map((g) => g['subject_offering_id']?.toString())
        .whereType<String>()
        .toSet();

    // 3. Get subject offerings for matching semester(s)
    var offeringsQuery = _client
        .from('subject_offerings')
        .select('''
          id,
          coefficient,
          subject_id,
          semester_id,
          subjects!inner (
            id,
            name,
            name_ar,
            name_en,
            code
          ),
          grade_components (
            id,
            name,
            display_name,
            exam_type_id,
            exam_type_code,
            name_ar,
            name_en,
            weight_percent
          )
        ''')
        .eq('class_id', enrollment['class_id']);

    final dynamic rawOfferingsResponse;
    if (targetSemesterIds.length == 1) {
      rawOfferingsResponse = await offeringsQuery
          .eq('semester_id', targetSemesterIds.first)
          .timeout(const Duration(seconds: 5));
    } else {
      rawOfferingsResponse = await offeringsQuery
          .filter('semester_id', 'in', targetSemesterIds.toList())
          .timeout(const Duration(seconds: 5));
    }

    final List<dynamic> rawOfferings = (rawOfferingsResponse as List?) ?? [];

    // Group offerings by normalized subject name / ID, and pick the best offering (preferring ones with grades)
    final Map<String, dynamic> chosenOfferingsMap = {};
    for (final offering in rawOfferings) {
      final subject = offering['subjects'] as Map<String, dynamic>?;
      final subName = (subject?['name']?.toString() ?? offering['subject_id']?.toString() ?? '').trim().toLowerCase();
      if (subName.isEmpty) continue;

      final existing = chosenOfferingsMap[subName];
      if (existing == null) {
        chosenOfferingsMap[subName] = offering;
      } else {
        // Compare how many grades each offering has
        final existingId = existing['id']?.toString();
        final currentId = offering['id']?.toString();
        final existingHasGrade = existingId != null && gradedOfferingIds.contains(existingId);
        final currentHasGrade = currentId != null && gradedOfferingIds.contains(currentId);

        if (!existingHasGrade && currentHasGrade) {
          chosenOfferingsMap[subName] = offering;
        } else if (existingHasGrade && currentHasGrade) {
          // Both have grades, pick the one with higher coefficient or more components
          final existingCoeff = (existing['coefficient'] as num?)?.toDouble() ?? 1.0;
          final currentCoeff = (offering['coefficient'] as num?)?.toDouble() ?? 1.0;
          if (currentCoeff > existingCoeff) {
            chosenOfferingsMap[subName] = offering;
          }
        }
      }
    }

    final List<dynamic> offerings = chosenOfferingsMap.values.toList();

    // Fetch teacher assignments for this class
    final Map<String, Map<String, String>> teacherMap = {};
    try {
      final teacherResp = await _client
          .from('teacher_assignments')
          .select('subject_id, teacher_id, users!teacher_id(full_name, photo_url, visible_in_student_app)')
          .eq('class_id', enrollment['class_id'])
          .eq('is_active', true);
      
      for (final ta in (teacherResp as List)) {
        final subjectId = ta['subject_id'] as String?;
        final teacherData = ta['users'] as Map<String, dynamic>?;
        final isVisible = teacherData != null && teacherData['visible_in_student_app'] != false;
        if (subjectId != null && isVisible) {
          teacherMap[subjectId] = {
            'name': teacherData['full_name'] as String? ?? '',
            'photo': teacherData['photo_url'] as String? ?? '',
          };
        }
      }
    } catch (_) {}

    // Build grade summaries
    final List<SubjectGradesSummary> summaries = [];

    for (final offering in offerings) {
      final subject = offering['subjects'] as Map<String, dynamic>;
      final components = (offering['grade_components'] as List?) ?? [];
      final coefficient = (offering['coefficient'] as num?)?.toDouble() ?? 1.0;
      final subjectId = offering['subject_id'] as String?;

      // Build component grades
      final List<ComponentGrade> componentGrades = [];
      double totalWeighted = 0;
      double totalWeight = 0;
      bool allGraded = true;

      for (final comp in components) {
        final grade = grades.firstWhere(
          (g) =>
              g['subject_offering_id'] == offering['id'] &&
              g['component_id'] == comp['id'],
          orElse: () => <String, dynamic>{},
        );

        final gradeValue = (grade['grade_value'] as num?)?.toDouble();
        final weightPercent = (comp['weight_percent'] as num?)?.toDouble() ?? 0;
        final status = grade['status']?.toString() ?? 'ND';
        final rawExamTypeId = comp['exam_type_id']?.toString().trim() ?? '';
        final rawExamCode = comp['exam_type_code']?.toString().trim() ?? '';
        final rawDisplayName = comp['display_name']?.toString().trim() ?? '';
        final rawCompName = comp['name']?.toString().trim() ?? '';

        final matchedExam = (rawExamTypeId.isNotEmpty
                ? examTypeLookup[rawExamTypeId]
                : null) ??
            (rawExamCode.isNotEmpty
                ? _matchExamTypeEntry(rawExamCode, examTypeLookup)
                : null) ??
            (rawDisplayName.isNotEmpty
                ? _matchExamTypeEntry(rawDisplayName, examTypeLookup)
                : null) ??
            _matchExamTypeEntry(rawCompName, examTypeLookup);

        final resolvedCompName = rawDisplayName.isNotEmpty
            ? rawDisplayName
            : ((matchedExam?['name']?.trim().isNotEmpty == true)
                ? matchedExam!['name']!.trim()
                : (rawCompName.isNotEmpty ? rawCompName : rawExamCode));

        final compNameAr = (comp['name_ar'] as String?)?.trim().isNotEmpty == true
            ? (comp['name_ar'] as String).trim()
            : matchedExam?['name_ar'];
        final compNameEn = (comp['name_en'] as String?)?.trim().isNotEmpty == true
            ? (comp['name_en'] as String).trim()
            : matchedExam?['name_en'];

        componentGrades.add(
          ComponentGrade(
            componentId: comp['id'],
            componentName: resolvedCompName,
            componentNameAr: compNameAr,
            componentNameEn: compNameEn,
            weightPercent: weightPercent,
            grade: gradeValue,
            status: status,
          ),
        );

        if (gradeValue != null) {
          totalWeighted += gradeValue * weightPercent;
          totalWeight += weightPercent;
        } else {
          allGraded = false;
        }
      }

      // Fallback to active curriculum exam_types if offering has no grade_components yet
      if (componentGrades.isEmpty && subjectId != null) {
        final fallbackCodes = curriculumExamCodesBySubjectId[subjectId];
        if (fallbackCodes != null && fallbackCodes.isNotEmpty) {
          final equalWeight = 100.0 / fallbackCodes.length;
          allGraded = false;
          for (final code in fallbackCodes) {
            final matchedExam = _matchExamTypeEntry(code, examTypeLookup);
            final displayName = (matchedExam?['name']?.trim().isNotEmpty == true)
                ? matchedExam!['name']!.trim()
                : code;
            componentGrades.add(
              ComponentGrade(
                componentId: '${offering['id']}_cur_$code',
                componentName: displayName,
                componentNameAr: matchedExam?['name_ar'],
                componentNameEn: matchedExam?['name_en'],
                weightPercent: equalWeight,
                grade: null,
                status: 'ND',
              ),
            );
          }
        }
      }

      // Calculate average
      double? average;
      if (allGraded && totalWeight > 0) {
        average = totalWeighted / totalWeight;
      }

      // Build weights display
      final weightsDisplay = componentGrades
          .map((c) {
            final cleanName = c.componentName.trim();
            final prefix = cleanName.length >= 2
                ? cleanName.substring(0, 2).toUpperCase()
                : cleanName.toUpperCase();
            return '$prefix: ${c.weightPercent.toStringAsFixed(0)}%';
          })
          .join(' | ');

      final teacher = subjectId != null ? teacherMap[subjectId] : null;

      summaries.add(
        SubjectGradesSummary(
          subjectOfferingId: offering['id'],
          subjectName: subject['name'],
          subjectNameAr: subject['name_ar'] as String?,
          subjectNameEn: subject['name_en'] as String?,
          subjectCode: subject['code'],
          coefficient: coefficient,
          weightsDisplay: weightsDisplay,
          components: componentGrades,
          average: average,
          teacherName: teacher?['name'],
          teacherPhotoUrl: teacher?['photo'],
        ),
      );
    }

    // If no offerings found, try using subject_assignments
    final result = summaries.isNotEmpty
        ? summaries
        : await _getGradesFromAssignments(
            enrollmentId: enrollmentId,
            gradeLevelId: gradeLevelId,
            sectionId: sectionId,
            semesterId: semesterId,
          );

    if (result.isNotEmpty) {
      await OfflineCacheService.instance.setJson(
        cacheKey,
        result.map((s) => s.toJson()).toList(),
        userId: userId,
        schoolId: schoolId.isNotEmpty ? schoolId : null,
      );
      if (semCacheKey != null) {
        await OfflineCacheService.instance.setJson(
          semCacheKey,
          result.map((s) => s.toJson()).toList(),
          userId: userId,
          schoolId: schoolId.isNotEmpty ? schoolId : null,
        );
      }
    }
    ConnectivityService.instance.reportNetworkSuccess();
    return result;
  } catch (e) {
    debugPrint('getStudentGrades error: $e');
    ConnectivityService.instance.reportNetworkError(e);
    final cachedList = getCachedGrades();
    if (cachedList != null) return cachedList;
    return [];
  }
}

  /// Fallback method using subject_assignments table
  Future<List<SubjectGradesSummary>> _getGradesFromAssignments({
    required String enrollmentId,
    required String gradeLevelId,
    String? sectionId,
    required String semesterId,
  }) async {
    // Get subject assignments for this grade level and section
    var query = _client
        .from('subject_assignments')
        .select('''
          id,
          coefficient,
          weekly_hours,
          is_main_subject,
          subject_id,
          subjects!inner (
            id,
            name,
            name_ar,
            name_en,
            code
          ),
          subject_exam_config (
            id,
            count_per_semester,
            weight,
            exam_type_id,
            exam_types!inner (
              id,
              name,
              name_ar,
              name_en,
              code
            )
          )
        ''')
        .eq('grade_level_id', gradeLevelId)
        .eq('is_active', true);

    if (sectionId != null) {
      query = query.or('section_id.eq.$sectionId,section_id.is.null');
    } else {
      query = query.isFilter('section_id', null);
    }

    final assignments = await query;

    final List<SubjectGradesSummary> summaries = [];

    for (final assignment in assignments) {
      final subject = assignment['subjects'] as Map<String, dynamic>;
      final examConfigs = (assignment['subject_exam_config'] as List?) ?? [];
      final coefficient =
          (assignment['coefficient'] as num?)?.toDouble() ?? 1.0;

      // Build component grades from exam configs
      final List<ComponentGrade> componentGrades = [];

      for (final config in examConfigs) {
        final examType = config['exam_types'] as Map<String, dynamic>;
        final weight = ((config['weight'] as num?)?.toDouble() ?? 0.25) * 100;

        componentGrades.add(
          ComponentGrade(
            componentId: config['id'],
            componentName: examType['name'],
            componentNameAr: examType['name_ar'] as String?,
            componentNameEn: examType['name_en'] as String?,
            weightPercent: weight,
            grade: null, // No grades yet
            status: 'ND',
          ),
        );
      }

      // If no exam configs, add default DC/DS
      if (componentGrades.isEmpty) {
        componentGrades.addAll([
          ComponentGrade(
            componentId: 'dc',
            componentName: 'Devoir de Contrôle',
            weightPercent: 25,
            grade: null,
            status: 'ND',
          ),
          ComponentGrade(
            componentId: 'ds',
            componentName: 'Devoir de Synthèse',
            weightPercent: 75,
            grade: null,
            status: 'ND',
          ),
        ]);
      }

      final weightsDisplay = componentGrades
          .map(
            (c) =>
                '${c.componentName.split(' ').map((w) => w[0]).join()}: ${c.weightPercent.toStringAsFixed(0)}%',
          )
          .join(' | ');

      summaries.add(
        SubjectGradesSummary(
          subjectOfferingId: assignment['id'],
          subjectName: subject['name'],
          subjectNameAr: subject['name_ar'] as String?,
          subjectNameEn: subject['name_en'] as String?,
          subjectCode: subject['code'],
          coefficient: coefficient,
          weightsDisplay: weightsDisplay,
          components: componentGrades,
          average: null,
        ),
      );
    }

    return summaries;
  }

  /// Calculate semester average
  double? calculateSemesterAverage(List<SubjectGradesSummary> grades) {
    double totalWeighted = 0;
    double totalCoeff = 0;

    for (final g in grades) {
      if (g.average != null) {
        totalWeighted += g.average! * g.coefficient;
        totalCoeff += g.coefficient;
      }
    }

    if (totalCoeff > 0) {
      return totalWeighted / totalCoeff;
    }
    return null;
  }

  /// Calculate annual average from semesters (Tunisian formula)
  /// Moyenne = (T1 + T2 + 2*T3) / 4 or (S1 + S2) / 2 for 2 semesters
  double? calculateAnnualAverage({
    double? semester1Average,
    double? semester2Average,
    double? semester3Average,
  }) {
    if (semester3Average != null &&
        semester1Average != null &&
        semester2Average != null) {
      // 3 trimesters formula
      return (semester1Average + semester2Average + 2 * semester3Average) / 4;
    } else if (semester1Average != null && semester2Average != null) {
      // 2 semesters
      return (semester1Average + semester2Average) / 2;
    }
    return null;
  }

  Future<Map<String, Map<String, String?>>> _loadExamTypeLookup(
    String schoolId,
  ) async {
    final trimmedSchoolId = schoolId.trim();
    if (trimmedSchoolId.isEmpty) return const {};
    try {
      final rows = await _client
          .from('exam_types')
          .select('id, code, name, name_ar, name_en')
          .eq('school_id', trimmedSchoolId)
          .timeout(const Duration(seconds: 4));

      final map = <String, Map<String, String?>>{};
      for (final r in (rows as List)) {
        final id = r['id']?.toString().trim() ?? '';
        final code = r['code']?.toString().trim().toUpperCase() ?? '';
        final rawName = r['name']?.toString().trim();
        final nameKey = rawName?.toUpperCase() ?? '';
        final entry = <String, String?>{
          'id': id,
          'code': code,
          'name': rawName,
          'name_ar': r['name_ar'] as String?,
          'name_en': r['name_en'] as String?,
        };
        if (id.isNotEmpty) map.putIfAbsent(id, () => entry);
        if (code.isNotEmpty) map.putIfAbsent(code, () => entry);
        if (nameKey.isNotEmpty) map.putIfAbsent(nameKey, () => entry);
      }
      return map;
    } catch (_) {
      return const {};
    }
  }

  Map<String, String?>? _matchExamTypeEntry(
    String rawComponentName,
    Map<String, Map<String, String?>> lookup,
  ) {
    if (lookup.isEmpty) return null;
    final key = rawComponentName.trim().toUpperCase();
    if (lookup.containsKey(key)) return lookup[key];

    const aliases = <String, List<String>>{
      'CC': ['CC', 'CONTROLE_CONTINU', 'DC', 'DEVOIR_CONTROLE'],
      'ORALE': ['ORALE', 'ORAL', 'TP_ORAL'],
      'SYNTHESE': ['SYNTHESE', 'DS', 'DEVOIR_SYNTHESE', 'EXAMEN_SYNTHESE'],
      'TP': ['TP', 'TRAVAUX_PRATIQUES', 'LAB'],
      'EXAMEN': ['EXAMEN', 'EXAM', 'FINAL'],
    };
    final candidates = aliases[key];
    if (candidates != null) {
      for (final alias in candidates) {
        if (lookup.containsKey(alias)) return lookup[alias];
      }
    }
    return null;
  }
}
