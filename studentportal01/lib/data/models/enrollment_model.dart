class EnrollmentModel {
  final String id;
  final String userId;
  final String classId;
  final String? groupId;
  final String academicYearId;
  final DateTime createdAt;
  
  // Joined data
  final ClassModel? classInfo;
  final GroupModel? groupInfo;
  final AcademicYearModel? academicYear;

  EnrollmentModel({
    required this.id,
    required this.userId,
    required this.classId,
    this.groupId,
    required this.academicYearId,
    required this.createdAt,
    this.classInfo,
    this.groupInfo,
    this.academicYear,
  });

  factory EnrollmentModel.fromJson(Map<String, dynamic> json) {
    return EnrollmentModel(
      id: json['id'] as String,
      userId: json['user_id'] as String,
      classId: json['class_id'] as String,
      groupId: json['group_id'] as String?,
      academicYearId: json['academic_year_id'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      classInfo: json['classes'] != null 
          ? ClassModel.fromJson(json['classes'] as Map<String, dynamic>)
          : null,
      groupInfo: json['groups'] != null 
          ? GroupModel.fromJson(json['groups'] as Map<String, dynamic>)
          : null,
      academicYear: json['academic_years'] != null 
          ? AcademicYearModel.fromJson(json['academic_years'] as Map<String, dynamic>)
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'class_id': classId,
      'group_id': groupId,
      'academic_year_id': academicYearId,
      'created_at': createdAt.toIso8601String(),
      if (classInfo != null) 'classes': classInfo!.toJson(),
      if (groupInfo != null) 'groups': groupInfo!.toJson(),
      if (academicYear != null) 'academic_years': academicYear!.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is EnrollmentModel &&
        other.id == id &&
        other.userId == userId &&
        other.classId == classId &&
        other.groupId == groupId &&
        other.academicYearId == academicYearId &&
        other.createdAt == createdAt &&
        other.classInfo == classInfo &&
        other.groupInfo == groupInfo &&
        other.academicYear == academicYear;
  }

  @override
  int get hashCode => Object.hash(
    id,
    userId,
    classId,
    groupId,
    academicYearId,
    createdAt,
    classInfo,
    groupInfo,
    academicYear,
  );
}

class ClassModel {
  final String id;
  final String schoolId;
  final String name;
  final String? level;
  final int? year;
  final String? section;
  final String? niveauId;
  final String? sectionId;
  final String? niveauName;
  final String? niveauCode;
  final String? sectionName;
  final String? sectionCode;
  final DateTime createdAt;

  ClassModel({
    required this.id,
    required this.schoolId,
    required this.name,
    this.level,
    this.year,
    this.section,
    this.niveauId,
    this.sectionId,
    this.niveauName,
    this.niveauCode,
    this.sectionName,
    this.sectionCode,
    required this.createdAt,
  });

  factory ClassModel.fromJson(Map<String, dynamic> json) {
    final niveauMap = json['niveaux'] as Map<String, dynamic>?;
    final sectionMap = json['sections'] as Map<String, dynamic>?;

    final resolvedNiveauName = niveauMap?['name'] as String? ?? json['niveau_name'] as String?;
    final resolvedNiveauCode = niveauMap?['code'] as String? ?? json['niveau_code'] as String?;
    final resolvedSectionName = sectionMap?['name'] as String? ?? json['section_name'] as String?;
    final resolvedSectionCode = sectionMap?['code'] as String? ?? json['section_code'] as String?;

    final resolvedLevel = json['level'] as String? ?? resolvedNiveauName ?? resolvedNiveauCode;
    final resolvedSection = json['section'] as String? ?? resolvedSectionName ?? resolvedSectionCode;

    return ClassModel(
      id: json['id'] as String,
      schoolId: (json['school_id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      level: resolvedLevel,
      year: json['year'] as int?,
      section: resolvedSection,
      niveauId: (json['niveau_id'] as String?) ?? niveauMap?['id'] as String?,
      sectionId: (json['section_id'] as String?) ?? sectionMap?['id'] as String?,
      niveauName: resolvedNiveauName,
      niveauCode: resolvedNiveauCode,
      sectionName: resolvedSectionName,
      sectionCode: resolvedSectionCode,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'] as String) ??
              DateTime.fromMillisecondsSinceEpoch(0)
          : DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'school_id': schoolId,
      'name': name,
      'level': level,
      'year': year,
      'section': section,
      'niveau_id': niveauId,
      'section_id': sectionId,
      'niveau_name': niveauName,
      'niveau_code': niveauCode,
      'section_name': sectionName,
      'section_code': sectionCode,
      'created_at': createdAt.toIso8601String(),
      if (niveauId != null || niveauName != null || niveauCode != null)
        'niveaux': {
          'id': niveauId,
          'name': niveauName,
          'code': niveauCode,
        },
      if (sectionId != null || sectionName != null || sectionCode != null)
        'sections': {
          'id': sectionId,
          'name': sectionName,
          'code': sectionCode,
        },
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ClassModel &&
        other.id == id &&
        other.schoolId == schoolId &&
        other.name == name &&
        other.level == level &&
        other.year == year &&
        other.section == section &&
        other.niveauId == niveauId &&
        other.sectionId == sectionId &&
        other.niveauName == niveauName &&
        other.niveauCode == niveauCode &&
        other.sectionName == sectionName &&
        other.sectionCode == sectionCode &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    schoolId,
    name,
    level,
    year,
    section,
    niveauId,
    sectionId,
    niveauName,
    niveauCode,
    sectionName,
    sectionCode,
    createdAt,
  );
}

class GroupModel {
  final String id;
  final String classId;
  final String name;
  final DateTime createdAt;

  GroupModel({
    required this.id,
    required this.classId,
    required this.name,
    required this.createdAt,
  });

  factory GroupModel.fromJson(Map<String, dynamic> json) {
    return GroupModel(
      id: json['id'] as String,
      classId: json['class_id'] as String,
      name: json['name'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'class_id': classId,
      'name': name,
      'created_at': createdAt.toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is GroupModel &&
        other.id == id &&
        other.classId == classId &&
        other.name == name &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(id, classId, name, createdAt);
}

class AcademicYearModel {
  final String id;
  final String schoolId;
  final String name;
  final DateTime startDate;
  final DateTime endDate;
  final bool isCurrent;
  final DateTime createdAt;

  AcademicYearModel({
    required this.id,
    required this.schoolId,
    required this.name,
    required this.startDate,
    required this.endDate,
    required this.isCurrent,
    required this.createdAt,
  });

  factory AcademicYearModel.fromJson(Map<String, dynamic> json) {
    return AcademicYearModel(
      id: json['id'] as String,
      schoolId: json['school_id'] as String,
      name: json['name'] as String,
      startDate: DateTime.parse(json['start_date'] as String),
      endDate: DateTime.parse(json['end_date'] as String),
      isCurrent: json['is_current'] as bool? ?? false,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'school_id': schoolId,
      'name': name,
      'start_date': startDate.toIso8601String(),
      'end_date': endDate.toIso8601String(),
      'is_current': isCurrent,
      'created_at': createdAt.toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AcademicYearModel &&
        other.id == id &&
        other.schoolId == schoolId &&
        other.name == name &&
        other.startDate == startDate &&
        other.endDate == endDate &&
        other.isCurrent == isCurrent &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    schoolId,
    name,
    startDate,
    endDate,
    isCurrent,
    createdAt,
  );
}
