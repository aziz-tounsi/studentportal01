class GradeModel {
  final String id;
  final String enrollmentId;
  final String subjectOfferingId;
  final String componentId;
  final double? gradeValue;
  final String status; // OK, ND, NP
  final DateTime? gradedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  GradeModel({
    required this.id,
    required this.enrollmentId,
    required this.subjectOfferingId,
    required this.componentId,
    this.gradeValue,
    required this.status,
    this.gradedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  factory GradeModel.fromJson(Map<String, dynamic> json) {
    return GradeModel(
      id: json['id'] as String,
      enrollmentId: json['enrollment_id'] as String,
      subjectOfferingId: json['subject_offering_id'] as String,
      componentId: json['component_id'] as String,
      gradeValue: (json['grade_value'] as num?)?.toDouble(),
      status: json['status'] as String,
      gradedAt: json['graded_at'] != null 
          ? DateTime.parse(json['graded_at'] as String)
          : null,
      createdAt: DateTime.parse(json['created_at'] as String),
      updatedAt: DateTime.parse(json['updated_at'] as String),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'enrollment_id': enrollmentId,
      'subject_offering_id': subjectOfferingId,
      'component_id': componentId,
      'grade_value': gradeValue,
      'status': status,
      'graded_at': gradedAt?.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  String get displayValue {
    if (status == 'ND') return 'ND';
    if (status == 'NP') return 'NP';
    if (gradeValue == null) return 'ND';
    return gradeValue!.toStringAsFixed(2);
  }

  bool get isGraded => status == 'OK' && gradeValue != null;
}

class SubjectGradesSummary {
  final String subjectOfferingId;
  final String subjectName;
  final String? subjectNameAr;
  final String? subjectNameEn;
  final String? subjectCode;
  final double coefficient;
  final List<ComponentGrade> components;
  final double? average;
  final String weightsDisplay; // e.g., "CC:40% | Examen:60%"
  final String? teacherName;
  final String? teacherPhotoUrl;

  SubjectGradesSummary({
    required this.subjectOfferingId,
    required this.subjectName,
    this.subjectNameAr,
    this.subjectNameEn,
    this.subjectCode,
    required this.coefficient,
    required this.components,
    this.average,
    required this.weightsDisplay,
    this.teacherName,
    this.teacherPhotoUrl,
  });

  /// Returns localized subject name based on active language code ('fr', 'ar', 'en').
  String localizedSubjectName(String lang) {
    final code = lang.toLowerCase();
    if (code == 'ar' &&
        subjectNameAr != null &&
        subjectNameAr!.trim().isNotEmpty) {
      return subjectNameAr!.trim();
    }
    if (code == 'en' &&
        subjectNameEn != null &&
        subjectNameEn!.trim().isNotEmpty) {
      return subjectNameEn!.trim();
    }
    if (subjectName.trim().isNotEmpty) return subjectName.trim();
    return subjectNameAr?.trim() ?? subjectNameEn?.trim() ?? '';
  }

  Map<String, dynamic> toJson() {
    return {
      'subject_offering_id': subjectOfferingId,
      'subject_name': subjectName,
      'subject_name_ar': subjectNameAr,
      'subject_name_en': subjectNameEn,
      'subject_code': subjectCode,
      'coefficient': coefficient,
      'components': components.map((c) => c.toJson()).toList(),
      'average': average,
      'weights_display': weightsDisplay,
      'teacher_name': teacherName,
      'teacher_photo_url': teacherPhotoUrl,
    };
  }

  factory SubjectGradesSummary.fromJson(Map<String, dynamic> json) {
    return SubjectGradesSummary(
      subjectOfferingId: json['subject_offering_id'] as String? ?? '',
      subjectName: json['subject_name'] as String? ?? '',
      subjectNameAr: json['subject_name_ar'] as String?,
      subjectNameEn: json['subject_name_en'] as String?,
      subjectCode: json['subject_code'] as String?,
      coefficient: (json['coefficient'] as num?)?.toDouble() ?? 1.0,
      components: (json['components'] as List?)
          ?.map((c) => ComponentGrade.fromJson(c as Map<String, dynamic>))
          .toList() ?? [],
      average: (json['average'] as num?)?.toDouble(),
      weightsDisplay: json['weights_display'] as String? ?? '',
      teacherName: json['teacher_name'] as String?,
      teacherPhotoUrl: json['teacher_photo_url'] as String?,
    );
  }
}

class ComponentGrade {
  final String componentId;
  final String componentName;
  final String? componentNameAr;
  final String? componentNameEn;
  final double weightPercent;
  final double? grade;
  final String status;

  ComponentGrade({
    required this.componentId,
    required this.componentName,
    this.componentNameAr,
    this.componentNameEn,
    required this.weightPercent,
    this.grade,
    required this.status,
  });

  /// Returns localized component/exam-type name based on active language code.
  String localizedComponentName(String lang, {String? fallback}) {
    final code = lang.toLowerCase();
    if (code == 'ar' &&
        componentNameAr != null &&
        componentNameAr!.trim().isNotEmpty) {
      return componentNameAr!.trim();
    }
    if (code == 'en' &&
        componentNameEn != null &&
        componentNameEn!.trim().isNotEmpty) {
      return componentNameEn!.trim();
    }
    if (fallback != null && fallback.trim().isNotEmpty) {
      return fallback.trim();
    }
    return componentName;
  }

  Map<String, dynamic> toJson() {
    return {
      'component_id': componentId,
      'component_name': componentName,
      'component_name_ar': componentNameAr,
      'component_name_en': componentNameEn,
      'weight_percent': weightPercent,
      'grade': grade,
      'status': status,
    };
  }

  factory ComponentGrade.fromJson(Map<String, dynamic> json) {
    return ComponentGrade(
      componentId: json['component_id'] as String? ?? '',
      componentName: json['component_name'] as String? ?? '',
      componentNameAr: json['component_name_ar'] as String?,
      componentNameEn: json['component_name_en'] as String?,
      weightPercent: (json['weight_percent'] as num?)?.toDouble() ?? 0.0,
      grade: (json['grade'] as num?)?.toDouble(),
      status: json['status'] as String? ?? 'ND',
    );
  }

  String get displayGrade {
    if (status == 'ND') return 'ND';
    if (status == 'NP') return 'NP';
    if (grade == null) return 'ND';
    return grade!.toStringAsFixed(2);
  }
}
