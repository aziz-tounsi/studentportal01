import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/utils/school_niveaux_scope.dart';
import '../data/models/grading_config_model.dart';
import '../data/models/student_result_model.dart';
import '../data/models/tunisian_coefficients.dart';

class ResultsRepository {
  final SupabaseClient _client;

  ResultsRepository(this._client);

  Future<String> _resolveSchoolId([String? explicitSchoolId]) async {
    if (explicitSchoolId != null && explicitSchoolId.isNotEmpty) {
      return explicitSchoolId;
    }
    final uid = _client.auth.currentUser?.id;
    if (uid == null) throw Exception('Non connecté');
    final row = await _client
        .from('users')
        .select('school_id')
        .eq('id', uid)
        .maybeSingle();
    final sid = row?['school_id']?.toString();
    if (sid == null || sid.isEmpty) {
      throw Exception('Établissement non disponible');
    }
    return sid;
  }

  /// Get all academic years (filtered by schoolId)
  Future<List<Map<String, dynamic>>> getAcademicYears({String? schoolId}) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    final response = await _client
        .from('academic_years')
        .select()
        .eq('school_id', resolvedSchoolId)
        .order('is_current', ascending: false)
        .order('start_date', ascending: false);
    return List<Map<String, dynamic>>.from(response);
  }

  /// Get semesters for an academic year (or all semesters if no year specified)
  Future<List<Map<String, dynamic>>> getSemesters(
    String? academicYearId, {
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    var query = _client
        .from('semesters')
        .select('id, name, number, start_date, end_date, academic_year_id, is_current')
        .eq('school_id', resolvedSchoolId);

    if (academicYearId != null && academicYearId.isNotEmpty) {
      query = query.eq('academic_year_id', academicYearId);
    }

    final response = await query.order('number', ascending: true);
    return List<Map<String, dynamic>>.from(response);
  }

  /// Get semesters for a specific academic year only
  Future<List<Map<String, dynamic>>> getSemestersForYear(
    String academicYearId, {
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    final response = await _client
        .from('semesters')
        .select('id, name, number, start_date, end_date, academic_year_id, is_current')
        .eq('school_id', resolvedSchoolId)
        .eq('academic_year_id', academicYearId)
        .order('number', ascending: true);

    return List<Map<String, dynamic>>.from(response);
  }

  /// Get all niveaux (grade levels scoped to active school)
  Future<List<Map<String, dynamic>>> getNiveaux({String? schoolId}) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    final signalFuture = SchoolNiveauxScope.loadSignal(_client, resolvedSchoolId);
    final response = await _client
        .from('niveaux')
        .select('id, name, code, display_order, is_active, has_sections')
        .eq('is_active', true)
        .order('display_order');
    final signal = await signalFuture;
    return SchoolNiveauxScope.filterRawNiveaux(
      List<Map<String, dynamic>>.from(response),
      signal,
    );
  }

  /// Get sections for a niveau (field/section)
  Future<List<Map<String, dynamic>>> getSectionsForNiveau(
    String niveauId,
  ) async {
    final response = await _client
        .from('niveau_sections')
        .select('sections!inner (id, name, code, display_order, is_active)')
        .eq('niveau_id', niveauId)
        .eq('is_active', true)
        .order('sections(display_order)');

    final rows = List<Map<String, dynamic>>.from(response);
    return rows
        .map((e) => e['sections'])
        .where((s) => s != null)
        .cast<Map<String, dynamic>>()
        .toList();
  }

  /// Get all classes scoped to active school
  Future<List<Map<String, dynamic>>> getClasses({String? schoolId}) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    final response = await _client
        .from('classes')
        .select(
          'id, name, niveau_id, section_id, school_id, is_active, niveaux(id, name, code), sections(id, name, code)',
        )
        .eq('school_id', resolvedSchoolId)
        .eq('is_active', true)
        .order('name');
    return List<Map<String, dynamic>>.from(response);
  }

  /// Get groups for a class scoped to active school
  Future<List<Map<String, dynamic>>> getGroups(
    String classId, {
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    final response = await _client
        .from('groups')
        .select()
        .eq('school_id', resolvedSchoolId)
        .eq('class_id', classId)
        .order('name');
    return List<Map<String, dynamic>>.from(response);
  }

  /// Get students enrolled in a class for the current academic year scoped to active school
  Future<List<Map<String, dynamic>>> getEnrolledStudents({
    String? academicYearId,
    String? classId,
    String? searchQuery,
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    var query = _client
        .from('enrollments')
        .select('''
          id,
          student_code,
          is_active,
          user_id,
          class_id,
          academic_year_id,
          users!inner (
            id,
            full_name,
            email,
            phone,
            photo_url,
            student_code,
            date_of_birth,
            gender,
            nationality,
            created_at,
            address
          ),
          classes!inner (
            id,
            name,
            niveau_id,
            section_id,
            niveaux (id, name, code),
            sections (id, name, code)
          )
        ''')
        .eq('school_id', resolvedSchoolId)
        .eq('is_active', true);

    // Filter by academic year if provided
    if (academicYearId != null && academicYearId.isNotEmpty) {
      query = query.eq('academic_year_id', academicYearId);
    }

    // Filter by class if provided
    if (classId != null && classId.isNotEmpty) {
      query = query.eq('class_id', classId);
    }

    final response = await query.order('student_code');

    List<Map<String, dynamic>> results = List<Map<String, dynamic>>.from(
      response,
    );

    // Filter by search query if provided - search in all fields
    if (searchQuery != null && searchQuery.isNotEmpty) {
      final lowerQuery = searchQuery.toLowerCase();
      final parsedAge = int.tryParse(lowerQuery);
      results = results.where((e) {
        final user = e['users'] as Map<String, dynamic>?;
        final classInfo = e['classes'] as Map<String, dynamic>?;
        final niveau = classInfo?['niveaux'] as Map<String, dynamic>?;

        final fullName = (user?['full_name'] ?? '').toString().toLowerCase();
        final email = (user?['email'] ?? '').toString().toLowerCase();
        final phone = (user?['phone'] ?? '').toString().toLowerCase();
        final address = (user?['address'] ?? '').toString().toLowerCase();
        final dateOfBirth = (user?['date_of_birth'] ?? '')
            .toString()
            .toLowerCase();
        final enrollmentCode = (e['student_code'] ?? '')
            .toString()
            .toLowerCase();
        final userCode = (user?['student_code'] ?? '').toString().toLowerCase();
        final className = (classInfo?['name'] ?? '').toString().toLowerCase();
        final niveauName = (niveau?['name'] ?? '').toString().toLowerCase();
        final niveauCode = (niveau?['code'] ?? '').toString().toLowerCase();

        int? age;
        final dobRaw = user?['date_of_birth'];
        if (dobRaw != null) {
          try {
            final dob = DateTime.parse(dobRaw.toString());
            final now = DateTime.now();
            age =
                now.year -
                dob.year -
                ((now.month < dob.month ||
                        (now.month == dob.month && now.day < dob.day))
                    ? 1
                    : 0);
          } catch (_) {
            age = null;
          }
        }

        return fullName.contains(lowerQuery) ||
            email.contains(lowerQuery) ||
            phone.contains(lowerQuery) ||
            address.contains(lowerQuery) ||
            dateOfBirth.contains(lowerQuery) ||
            enrollmentCode.contains(lowerQuery) ||
            userCode.contains(lowerQuery) ||
            className.contains(lowerQuery) ||
            niveauName.contains(lowerQuery) ||
            niveauCode.contains(lowerQuery) ||
            (parsedAge != null && age == parsedAge);
      }).toList();
    }

    return results;
  }

  /// Get subject offerings for a class and semester scoped to active school
  Future<List<Map<String, dynamic>>> getSubjectOfferings({
    required String classId,
    required String semesterId,
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    final response = await _client
        .from('subject_offerings')
        .select('''
          id,
          coefficient,
          total_hours,
          subject_id,
          semester_id,
          class_id,
          subjects!inner (
            id,
            name,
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
        .eq('school_id', resolvedSchoolId)
        .eq('class_id', classId)
        .eq('semester_id', semesterId);
    return List<Map<String, dynamic>>.from(response);
  }

  /// Get grades for a student enrollment scoped to active school
  Future<List<Map<String, dynamic>>> getStudentGrades({
    required String enrollmentId,
    String? semesterId,
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    var query = _client
        .from('grades')
        .select('''
          id,
          enrollment_id,
          student_id,
          subject_offering_id,
          component_id,
          grade_value,
          status,
          graded_at,
          grade_components!inner (
            id,
            name,
            display_name,
            exam_type_id,
            exam_type_code,
            name_ar,
            name_en,
            weight_percent,
            subject_offering_id
          ),
          subject_offerings!inner (
            id,
            school_id,
            coefficient,
            semester_id,
            subjects!inner (
              id,
              name,
              code
            )
          )
        ''')
        .eq('enrollment_id', enrollmentId)
        .eq('subject_offerings.school_id', resolvedSchoolId);

    if (semesterId != null) {
      query = query.eq('subject_offerings.semester_id', semesterId);
    }

    final response = await query;
    return List<Map<String, dynamic>>.from(response);
  }

  /// Get all grades for a class scoped to active school
  Future<List<Map<String, dynamic>>> getClassGrades({
    required String classId,
    required String academicYearId,
    String? semesterId,
    String? groupId,
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    // First get all enrollments
    var enrollmentQuery = _client
        .from('enrollments')
        .select('id, user_id, student_code')
        .eq('school_id', resolvedSchoolId)
        .eq('class_id', classId)
        .eq('academic_year_id', academicYearId)
        .eq('is_active', true);

    if (groupId != null) {
      enrollmentQuery = enrollmentQuery.eq('group_id', groupId);
    }

    final enrollments = await enrollmentQuery;
    final enrollmentIds = (enrollments as List)
        .map((e) => e['id'] as String)
        .toList();

    if (enrollmentIds.isEmpty) return [];

    // Get all grades for these enrollments scoped to active school
    var gradesQuery = _client
        .from('grades')
        .select('''
          id,
          enrollment_id,
          student_id,
          subject_offering_id,
          component_id,
          grade_value,
          status,
          graded_at,
          grade_components (
            id,
            name,
            weight_percent
          ),
          subject_offerings!inner (
            id,
            school_id,
            coefficient,
            semester_id,
            subjects (
              id,
              name,
              code
            )
          )
        ''')
        .eq('subject_offerings.school_id', resolvedSchoolId)
        .inFilter('enrollment_id', enrollmentIds);

    final response = await gradesQuery;
    return List<Map<String, dynamic>>.from(response);
  }

  /// Save or update a grade (verifying enrollment and offering belong to active school)
  Future<void> saveGrade({
    required String enrollmentId,
    required String studentId,
    required String subjectOfferingId,
    required String componentId,
    required double? value,
    required String status,
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    final enrollmentCheck = await _client
        .from('enrollments')
        .select('id')
        .eq('id', enrollmentId)
        .eq('school_id', resolvedSchoolId)
        .maybeSingle();
    if (enrollmentCheck == null) {
      throw Exception('Inscription introuvable pour cet établissement.');
    }

    final offeringCheck = await _client
        .from('subject_offerings')
        .select('id')
        .eq('id', subjectOfferingId)
        .eq('school_id', resolvedSchoolId)
        .maybeSingle();
    if (offeringCheck == null) {
      throw Exception('Matière introuvable pour cet établissement.');
    }

    // Check if grade exists
    final existing = await _client
        .from('grades')
        .select('id')
        .eq('enrollment_id', enrollmentId)
        .eq('subject_offering_id', subjectOfferingId)
        .eq('component_id', componentId)
        .maybeSingle();

    if (existing != null) {
      // Update
      await _client
          .from('grades')
          .update({
            'grade_value': value,
            'status': status,
            'graded_at': value != null
                ? DateTime.now().toIso8601String()
                : null,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('id', existing['id']);
    } else {
      // Insert
      await _client.from('grades').insert({
        'enrollment_id': enrollmentId,
        'student_id': studentId,
        'subject_offering_id': subjectOfferingId,
        'component_id': componentId,
        'grade_value': value,
        'status': status,
        'graded_at': value != null ? DateTime.now().toIso8601String() : null,
      });
    }
  }

  /// Save multiple grades at once
  Future<void> saveBulkGrades(
    List<Map<String, dynamic>> grades, {
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    for (final grade in grades) {
      await saveGrade(
        enrollmentId: grade['enrollment_id'],
        studentId: grade['student_id'],
        subjectOfferingId: grade['subject_offering_id'],
        componentId: grade['component_id'],
        value: grade['grade_value'],
        status: grade['status'] ?? 'graded',
        schoolId: resolvedSchoolId,
      );
    }
  }

  /// Calculate student result scoped to active school
  Future<StudentResult> calculateStudentResult({
    required String enrollmentId,
    required GradingConfiguration config,
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    // Get enrollment details
    final enrollment = await _client
        .from('enrollments')
        .select('''
          id,
          student_code,
          user_id,
          class_id,
          group_id,
          academic_year_id,
          users!inner (
            id,
            full_name,
            photo_url
          ),
          classes!inner (
            id,
            name
          ),
          groups (
            id,
            name
          ),
          academic_years!inner (
            id,
            name
          )
        ''')
        .eq('id', enrollmentId)
        .eq('school_id', resolvedSchoolId)
        .single();

    final user = enrollment['users'] as Map<String, dynamic>;
    final classData = enrollment['classes'] as Map<String, dynamic>;
    final groupData = enrollment['groups'] as Map<String, dynamic>?;
    final yearData = enrollment['academic_years'] as Map<String, dynamic>;

    // Get semesters
    final semesters = await getSemesters(yearData['id'], schoolId: resolvedSchoolId);

    // Build semester results
    final semesterResults = <SemesterResult>[];

    for (final semester in semesters) {
      // Get subject offerings for this class/semester
      final offerings = await getSubjectOfferings(
        classId: classData['id'],
        semesterId: semester['id'],
        schoolId: resolvedSchoolId,
      );

      // Get grades for this enrollment
      final grades = await getStudentGrades(
        enrollmentId: enrollmentId,
        semesterId: semester['id'],
        schoolId: resolvedSchoolId,
      );

      // Build subject results
      final subjectResults = <SubjectResult>[];

      for (final offering in offerings) {
        final subject = offering['subjects'] as Map<String, dynamic>;
        // Components available for future use if needed
        // final components = offering['grade_components'] as List<dynamic>? ?? [];

        // Get grades for this subject offering
        final subjectGrades = grades
            .where((g) => g['subject_offering_id'] == offering['id'])
            .map((g) => GradeEntry.fromJson(g))
            .toList();

        // Get formula for this subject
        final formula = config.getFormulaForSubject(subject['code'] ?? '');

        subjectResults.add(
          SubjectResult(
            subjectId: subject['id'],
            subjectOfferingId: offering['id'],
            subjectName: subject['name'],
            subjectCode: subject['code'] ?? '',
            coefficient: (offering['coefficient'] as num).toDouble(),
            grades: subjectGrades,
            formula: formula,
          ),
        );
      }

      semesterResults.add(
        SemesterResult(
          semesterId: semester['id'],
          semesterName: semester['name'],
          semesterNumber: semester['number'],
          subjects: subjectResults,
        ),
      );
    }

    return StudentResult(
      studentId: user['id'],
      enrollmentId: enrollmentId,
      studentName: user['full_name'],
      studentCode: enrollment['student_code'] ?? '',
      photoUrl: user['photo_url'],
      className: classData['name'],
      groupName: groupData?['name'],
      academicYearId: yearData['id'],
      academicYearName: yearData['name'],
      semesters: semesterResults,
    );
  }

  /// Calculate class results with rankings
  Future<ClassResult> calculateClassResult({
    required String classId,
    required String academicYearId,
    required GradingConfiguration config,
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    // Get class details within active school
    final classData = await _client
        .from('classes')
        .select()
        .eq('id', classId)
        .eq('school_id', resolvedSchoolId)
        .single();

    final yearData = await _client
        .from('academic_years')
        .select()
        .eq('id', academicYearId)
        .eq('school_id', resolvedSchoolId)
        .single();

    // Get all enrollments within active school
    var enrollments = await getEnrolledStudents(
      academicYearId: academicYearId,
      classId: classId,
      schoolId: resolvedSchoolId,
    );

    if (enrollments.isEmpty) {
      enrollments = await getEnrolledStudents(
        academicYearId: null,
        classId: classId,
        schoolId: resolvedSchoolId,
      );
    }

    // Calculate result for each student
    final studentResults = <StudentResult>[];

    for (final enrollment in enrollments) {
      final result = await calculateStudentResult(
        enrollmentId: enrollment['id'],
        config: config,
      );
      studentResults.add(result);
    }

    final classResult = ClassResult(
      classId: classId,
      className: classData['name'],
      academicYearId: academicYearId,
      academicYearName: yearData['name'],
      students: studentResults,
    );

    // Return with rankings calculated
    return ClassResult(
      classId: classResult.classId,
      className: classResult.className,
      academicYearId: classResult.academicYearId,
      academicYearName: classResult.academicYearName,
      students: classResult.rankedStudents,
    );
  }

  /// Save grading configuration scoped to school
  Future<void> saveGradingConfiguration(
    GradingConfiguration config, {
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    final key = 'grading_config_${config.id}';
    final existing = await _client
        .from('app_settings')
        .select('id')
        .eq('school_id', resolvedSchoolId)
        .eq('key', key)
        .maybeSingle();

    final payload = {
      'school_id': resolvedSchoolId,
      'key': key,
      'value': config.toJson(),
      'description':
          'Grading configuration for ${config.level.label} ${config.section?.label ?? ''}',
      'updated_at': DateTime.now().toIso8601String(),
    };

    if (existing != null) {
      await _client
          .from('app_settings')
          .update(payload)
          .eq('id', existing['id'])
          .eq('school_id', resolvedSchoolId);
    } else {
      await _client.from('app_settings').insert(payload);
    }
  }

  /// Load grading configuration scoped to school
  Future<GradingConfiguration?> loadGradingConfiguration(
    String configId, {
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    final result = await _client
        .from('app_settings')
        .select('value')
        .eq('school_id', resolvedSchoolId)
        .eq('key', 'grading_config_$configId')
        .maybeSingle();

    if (result == null) return null;
    return GradingConfiguration.fromJson(result['value']);
  }

  /// Get or create default configuration for a class scoped to school
  Future<GradingConfiguration> getConfigurationForClass(
    String classId, {
    String? schoolId,
  }) async {
    final resolvedSchoolId = await _resolveSchoolId(schoolId);
    // Get class details within active school
    final classData = await _client
        .from('classes')
        .select('*, niveaux(code, cycle)')
        .eq('id', classId)
        .eq('school_id', resolvedSchoolId)
        .single();

    final year = classData['year'] as int?;
    final section = classData['section'] as String?;
    final niveau = classData['niveaux'] as Map<String, dynamic>?;
    final niveauCode = niveau?['code']?.toString().toUpperCase();

    // Determine education level
    EducationLevel level;
    switch (niveauCode) {
      case '1P': level = EducationLevel.primaire1; break;
      case '2P': level = EducationLevel.primaire2; break;
      case '3P': level = EducationLevel.primaire3; break;
      case '4P': level = EducationLevel.primaire4; break;
      case '5P': level = EducationLevel.primaire5; break;
      case '6P': level = EducationLevel.primaire6; break;
      case '7B': level = EducationLevel.college7; break;
      case '8B': level = EducationLevel.college8; break;
      case '9B': level = EducationLevel.college9; break;
      case '1S': level = EducationLevel.lycee1; break;
      case '2S': level = EducationLevel.lycee2; break;
      case '3S': level = EducationLevel.lycee3; break;
      case '4S': level = EducationLevel.lycee4; break;
      default:
        if (year == null || year <= 0 || year == 1) {
          level = EducationLevel.lycee1;
        } else if (year == 2) {
          level = EducationLevel.lycee2;
        } else if (year == 3) {
          level = EducationLevel.lycee3;
        } else {
          level = EducationLevel.lycee4;
        }
    }

    // Determine section
    AcademicSection? academicSection;
    if (section != null) {
      final lowerSection = section.toLowerCase();
      if (lowerSection.contains('math')) {
        academicSection = AcademicSection.math;
      } else if (lowerSection.contains('science') ||
          lowerSection.contains('exp')) {
        academicSection = AcademicSection.sciences;
      } else if (lowerSection.contains('tech')) {
        academicSection = AcademicSection.technique;
      } else if (lowerSection.contains('eco') ||
          lowerSection.contains('gest')) {
        academicSection = AcademicSection.economie;
      } else if (lowerSection.contains('lettre')) {
        academicSection = AcademicSection.lettres;
      } else if (lowerSection.contains('info')) {
        academicSection = AcademicSection.informatique;
      }
    }

    // Try to load saved config
    final configId = '${level.name}_${academicSection?.name ?? 'default'}';
    final savedConfig = await loadGradingConfiguration(
      configId,
      schoolId: resolvedSchoolId,
    );

    if (savedConfig != null) {
      return savedConfig;
    }

    // Return default config
    return TunisianCoefficientTables.getDefaultConfiguration(
      level,
      academicSection,
    );
  }
}
