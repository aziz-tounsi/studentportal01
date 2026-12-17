class AbsenceRecordModel {
  final String id;
  final String enrollmentId;
  final String subjectOfferingId;
  final DateTime date;
  final double hoursAbsent;
  final String? sessionType;
  final String? reason;
  final bool justified;
  final DateTime createdAt;

  AbsenceRecordModel({
    required this.id,
    required this.enrollmentId,
    required this.subjectOfferingId,
    required this.date,
    required this.hoursAbsent,
    this.sessionType,
    this.reason,
    required this.justified,
    required this.createdAt,
  });

  factory AbsenceRecordModel.fromJson(Map<String, dynamic> json) {
    DateTime parsedDate;
    try {
      parsedDate = json['date'] != null ? DateTime.parse(json['date'] as String) : DateTime.now();
    } catch (_) {
      parsedDate = DateTime.now();
    }
    DateTime parsedCreatedAt;
    try {
      parsedCreatedAt = json['created_at'] != null ? DateTime.parse(json['created_at'] as String) : DateTime.now();
    } catch (_) {
      parsedCreatedAt = DateTime.now();
    }
    return AbsenceRecordModel(
      id: json['id'] as String? ?? '',
      enrollmentId: json['enrollment_id'] as String? ?? '',
      subjectOfferingId: json['subject_offering_id'] as String? ?? '',
      date: parsedDate,
      hoursAbsent: (json['hours_absent'] as num?)?.toDouble() ?? 0.0,
      sessionType: json['session_type'] as String?,
      reason: json['reason'] as String?,
      justified: json['justified'] as bool? ?? false,
      createdAt: parsedCreatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'enrollment_id': enrollmentId,
      'subject_offering_id': subjectOfferingId,
      'date': date.toIso8601String().split('T')[0],
      'hours_absent': hoursAbsent,
      'session_type': sessionType,
      'reason': reason,
      'justified': justified,
      'created_at': createdAt.toIso8601String(),
    };
  }
}

class AbsenceThresholdModel {
  final String id;
  final String schoolId;
  final double warningPercent;
  final double criticalPercent;
  final double eliminationPercent;
  final String warningMessage;
  final String criticalMessage;
  final String eliminationMessage;
  final DateTime createdAt;

  AbsenceThresholdModel({
    required this.id,
    required this.schoolId,
    required this.warningPercent,
    required this.criticalPercent,
    required this.eliminationPercent,
    required this.warningMessage,
    required this.criticalMessage,
    required this.eliminationMessage,
    required this.createdAt,
  });

  factory AbsenceThresholdModel.fromJson(Map<String, dynamic> json) {
    return AbsenceThresholdModel(
      id: json['id'] as String,
      schoolId: json['school_id'] as String,
      warningPercent: (json['warning_percent'] as num).toDouble(),
      criticalPercent: (json['critical_percent'] as num).toDouble(),
      eliminationPercent: (json['elimination_percent'] as num).toDouble(),
      warningMessage: json['warning_message'] as String,
      criticalMessage: json['critical_message'] as String,
      eliminationMessage: json['elimination_message'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'school_id': schoolId,
      'warning_percent': warningPercent,
      'critical_percent': criticalPercent,
      'elimination_percent': eliminationPercent,
      'warning_message': warningMessage,
      'critical_message': criticalMessage,
      'elimination_message': eliminationMessage,
      'created_at': createdAt.toIso8601String(),
    };
  }
}

class SubjectAbsenceSummary {
  final String subjectOfferingId;
  final String subjectName;
  final String? subjectNameAr;
  final String? subjectNameEn;
  final String? subjectCode;
  final double totalHours;
  final double weeklyCiHours;
  final double weeklyTpHours;
  final int weeks;
  final double totalAbsentHours;
  final double absencePercent;
  final AbsenceLevel level;
  final String? warningMessage;
  final String? teacherName;
  final String? teacherPhotoUrl;

  SubjectAbsenceSummary({
    required this.subjectOfferingId,
    required this.subjectName,
    this.subjectNameAr,
    this.subjectNameEn,
    this.subjectCode,
    required this.totalHours,
    required this.weeklyCiHours,
    required this.weeklyTpHours,
    required this.weeks,
    required this.totalAbsentHours,
    required this.absencePercent,
    required this.level,
    this.warningMessage,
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
      'total_hours': totalHours,
      'weekly_ci_hours': weeklyCiHours,
      'weekly_tp_hours': weeklyTpHours,
      'weeks': weeks,
      'total_absent_hours': totalAbsentHours,
      'absence_percent': absencePercent,
      'level': level.name,
      'warning_message': warningMessage,
      'teacher_name': teacherName,
      'teacher_photo_url': teacherPhotoUrl,
    };
  }

  factory SubjectAbsenceSummary.fromJson(Map<String, dynamic> json) {
    return SubjectAbsenceSummary(
      subjectOfferingId: json['subject_offering_id'] as String? ?? '',
      subjectName: json['subject_name'] as String? ?? '',
      subjectNameAr: json['subject_name_ar'] as String?,
      subjectNameEn: json['subject_name_en'] as String?,
      subjectCode: json['subject_code'] as String?,
      totalHours: (json['total_hours'] as num?)?.toDouble() ?? 0.0,
      weeklyCiHours: (json['weekly_ci_hours'] as num?)?.toDouble() ?? 0.0,
      weeklyTpHours: (json['weekly_tp_hours'] as num?)?.toDouble() ?? 0.0,
      weeks: (json['weeks'] as num?)?.toInt() ?? 0,
      totalAbsentHours: (json['total_absent_hours'] as num?)?.toDouble() ?? 0.0,
      absencePercent: (json['absence_percent'] as num?)?.toDouble() ?? 0.0,
      level: AbsenceLevel.values.firstWhere(
        (e) => e.name == json['level'],
        orElse: () => AbsenceLevel.normal,
      ),
      warningMessage: json['warning_message'] as String?,
      teacherName: json['teacher_name'] as String?,
      teacherPhotoUrl: json['teacher_photo_url'] as String?,
    );
  }
}

enum AbsenceLevel {
  normal,
  warning,
  critical,
  eliminated,
}
