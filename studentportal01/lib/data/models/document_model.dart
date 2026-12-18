import '../../core/l10n/app_localizations.dart';

class DocumentTypeHelper {
  static const Map<String, String> types = {
    'administrative': 'Administratif',
    'attestation': 'Attestation de scolarité',
    'releve_notes': 'Relevé de notes',
    'certificat': 'Certificat d\'inscription',
    'carte_etudiant': 'Carte d\'élève',
    'exams': 'Examens & Évaluations',
    'planning': 'Emploi du temps & Planning',
    'courses': 'Supports de cours & Syllabus',
    'stage_pfe': 'Convention de stage / PFE',
    'reglement': 'Règlement intérieur',
    'other': 'Autre document',
  };

  static String getLabel(String? category, [AppLocalizations? l10n]) {
    if (category == null || category.isEmpty || category == 'all' || category == '__ALL__') {
      return l10n?.allTypes ?? 'Tous les types';
    }
    if (l10n != null) {
      final key = 'doc_type_$category';
      final localized = l10n.translate(key);
      if (localized != key && localized.isNotEmpty) {
        return localized;
      }
    }
    return types[category] ?? (category[0].toUpperCase() + category.substring(1));
  }
}

class DocumentRecipientStudent {
  final String id;
  final String name;
  final String? code;

  const DocumentRecipientStudent({
    required this.id,
    required this.name,
    this.code,
  });

  String serialize() => '$id|$name|${code ?? ''}';

  static DocumentRecipientStudent? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parts = trimmed.split('|');
    final id = parts.isNotEmpty ? parts[0].trim() : '';
    if (id.isEmpty) return null;
    final name = parts.length > 1 && parts[1].trim().isNotEmpty
        ? parts[1].trim()
        : 'Élève';
    final code = parts.length > 2 && parts[2].trim().isNotEmpty
        ? parts[2].trim()
        : null;
    return DocumentRecipientStudent(id: id, name: name, code: code);
  }
}

class DocumentAttachment {
  final String fileUrl;
  final String fileName;
  final int? fileSize;
  final String? mimeType;

  const DocumentAttachment({
    required this.fileUrl,
    required this.fileName,
    this.fileSize,
    this.mimeType,
  });

  factory DocumentAttachment.fromJson(
    Map<String, dynamic> json, {
    String fallbackName = 'Document',
  }) {
    final rawName = json['file_name']?.toString().trim();
    return DocumentAttachment(
      fileUrl: json['file_url']?.toString() ?? '',
      fileName:
          (rawName != null && rawName.isNotEmpty) ? rawName : fallbackName,
      fileSize: json['file_size'] is int
          ? json['file_size'] as int
          : int.tryParse(json['file_size']?.toString() ?? ''),
      mimeType: json['mime_type']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'file_url': fileUrl,
        'file_name': fileName,
        'file_size': fileSize,
        'mime_type': mimeType,
      };

  String get displayFileSize {
    if (fileSize == null) return '';
    if (fileSize! < 1024) return '$fileSize B';
    if (fileSize! < 1024 * 1024) {
      return '${(fileSize! / 1024).toStringAsFixed(1)} KB';
    }
    return '${(fileSize! / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String get fileExtension {
    final lowerName = fileName.toLowerCase();
    if (lowerName.contains('.')) {
      return lowerName.split('.').last.toUpperCase();
    }
    if (mimeType != null && mimeType!.contains('/')) {
      return mimeType!.split('/').last.toUpperCase();
    }
    return 'DOC';
  }

  bool get isPdf {
    final lowerName = fileName.toLowerCase();
    return mimeType == 'application/pdf' || lowerName.endsWith('.pdf');
  }

  bool get isImage {
    final lowerName = fileName.toLowerCase();
    return (mimeType?.startsWith('image/') ?? false) ||
        lowerName.endsWith('.png') ||
        lowerName.endsWith('.jpg') ||
        lowerName.endsWith('.jpeg') ||
        lowerName.endsWith('.webp') ||
        lowerName.endsWith('.gif');
  }
}

class DocumentModel {
  final String id;
  final String schoolId;
  final String? classId;
  final String title;
  final String? description;
  final String category; // administrative, attestation, releve_notes, certificat, carte_etudiant, exams, planning, courses, stage_pfe, reglement, other
  final int? semester;
  final String fileUrl;
  final String fileName;
  final int? fileSize;
  final String? mimeType;
  final String? uploadedBy;
  final String? studentId;
  final String? studentName;
  final String? studentCode;
  final String? groupId;
  final String? groupName;
  final String? groupClassName;
  final List<DocumentRecipientStudent> targetStudents;
  final List<DocumentAttachment> attachments;
  final List<String> siblingIds;
  final DateTime createdAt;

  DocumentModel({
    required this.id,
    required this.schoolId,
    this.classId,
    required this.title,
    this.description,
    required this.category,
    this.semester,
    required this.fileUrl,
    required this.fileName,
    this.fileSize,
    this.mimeType,
    this.uploadedBy,
    this.studentId,
    this.studentName,
    this.studentCode,
    this.groupId,
    this.groupName,
    this.groupClassName,
    this.targetStudents = const [],
    this.attachments = const [],
    this.siblingIds = const [],
    required this.createdAt,
  });

  static final RegExp _semesterTagRegex =
      RegExp(r'\[Semestre:\s*(\d+)\]', caseSensitive: false);
  static final RegExp _typeTagRegex =
      RegExp(r'\[Type:\s*([^\]]+)\]', caseSensitive: false);
  static final RegExp _studentTagRegex =
      RegExp(r'\[Student:\s*([^\]]+)\]', caseSensitive: false);
  static final RegExp _studentsTagRegex =
      RegExp(r'\[Students:\s*([^\]]+)\]', caseSensitive: false);
  static final RegExp _groupTagRegex =
      RegExp(r'\[Group:\s*([^\]]+)\]', caseSensitive: false);
  static final RegExp _allMetaTagsRegex =
      RegExp(r'\s*\[(?:Semestre|Type|Student|Students|Group):\s*[^\]]*\]', caseSensitive: false);

  factory DocumentModel.fromJson(Map<String, dynamic> json) {
    final rawDescription = json['description'] as String?;

    int? parsedSemester = json['semester'] is int
        ? json['semester'] as int
        : int.tryParse(json['semester']?.toString() ?? '');
    if (parsedSemester == null && rawDescription != null) {
      final semMatch = _semesterTagRegex.firstMatch(rawDescription);
      if (semMatch != null) {
        parsedSemester = int.tryParse(semMatch.group(1) ?? '');
      }
    }

    String? parsedType;
    if (rawDescription != null) {
      final typeMatch = _typeTagRegex.firstMatch(rawDescription);
      if (typeMatch != null) {
        final rawType = typeMatch.group(1)?.trim();
        if (rawType != null && rawType.isNotEmpty) {
          parsedType = rawType;
        }
      }
    }

    String? parsedStudentId = json['student_id'] as String?;
    String? parsedStudentName = json['student_name'] as String?;
    String? parsedStudentCode = json['student_code'] as String?;
    final parsedTargetStudents = <DocumentRecipientStudent>[];

    if (rawDescription != null) {
      final studentsMatch = _studentsTagRegex.firstMatch(rawDescription);
      if (studentsMatch != null) {
        final rawEntries = (studentsMatch.group(1) ?? '').split(';;');
        for (final entry in rawEntries) {
          final parsed = DocumentRecipientStudent.tryParse(entry);
          if (parsed != null &&
              !parsedTargetStudents.any((s) => s.id == parsed.id)) {
            parsedTargetStudents.add(parsed);
          }
        }
      }

      if ((parsedStudentId == null || parsedStudentId.isEmpty)) {
        final studentMatch = _studentTagRegex.firstMatch(rawDescription);
        if (studentMatch != null) {
          final parts = (studentMatch.group(1) ?? '').split('|');
          if (parts.isNotEmpty && parts[0].trim().isNotEmpty) {
            parsedStudentId = parts[0].trim();
          }
          if (parts.length > 1 && parts[1].trim().isNotEmpty) {
            parsedStudentName = parts[1].trim();
          }
          if (parts.length > 2 && parts[2].trim().isNotEmpty) {
            parsedStudentCode = parts[2].trim();
          }
        }
      }
    }

    if (parsedStudentId != null &&
        parsedStudentId.isNotEmpty &&
        !parsedTargetStudents.any((s) => s.id == parsedStudentId)) {
      parsedTargetStudents.insert(
        0,
        DocumentRecipientStudent(
          id: parsedStudentId,
          name: parsedStudentName ?? 'Élève',
          code: parsedStudentCode,
        ),
      );
    } else if (parsedStudentId == null && parsedTargetStudents.length == 1) {
      parsedStudentId = parsedTargetStudents.first.id;
      parsedStudentName = parsedTargetStudents.first.name;
      parsedStudentCode = parsedTargetStudents.first.code;
    }

    String? parsedGroupId = json['group_id']?.toString();
    String? parsedGroupName;
    String? parsedGroupClassName;
    if (rawDescription != null) {
      final groupMatch = _groupTagRegex.firstMatch(rawDescription);
      if (groupMatch != null) {
        final parts = (groupMatch.group(1) ?? '').split('|');
        if (parts.isNotEmpty && parts[0].trim().isNotEmpty) {
          parsedGroupId ??= parts[0].trim();
        }
        if (parts.length > 1 && parts[1].trim().isNotEmpty) {
          parsedGroupName = parts[1].trim();
        }
        if (parts.length > 2 && parts[2].trim().isNotEmpty) {
          parsedGroupClassName = parts[2].trim();
        }
      }
    }

    final dbCategory = json['category'] as String? ?? 'other';
    final effectiveCategory = parsedType ?? dbCategory;

    final rawTitle = json['title'] as String? ?? '';
    final rawFileUrl = json['file_url'] as String? ?? '';
    final rawFileName = json['file_name'] as String? ?? rawTitle;
    final parsedAttachments = <DocumentAttachment>[];
    final rawAtt = json['attachments'];
    if (rawAtt is List) {
      for (final item in rawAtt) {
        if (item is Map<String, dynamic>) {
          final parsed = DocumentAttachment.fromJson(
            item,
            fallbackName: rawFileName,
          );
          if (parsed.fileUrl.isNotEmpty) parsedAttachments.add(parsed);
        } else if (item is Map) {
          final parsed = DocumentAttachment.fromJson(
            Map<String, dynamic>.from(item),
            fallbackName: rawFileName,
          );
          if (parsed.fileUrl.isNotEmpty) parsedAttachments.add(parsed);
        }
      }
    }

    return DocumentModel(
      id: json['id'] as String,
      schoolId: json['school_id'] as String,
      classId: json['class_id'] as String?,
      title: rawTitle,
      description: rawDescription,
      category: effectiveCategory,
      semester: parsedSemester,
      fileUrl: rawFileUrl,
      fileName: rawFileName,
      fileSize: json['file_size'] is int
          ? json['file_size'] as int
          : int.tryParse(json['file_size']?.toString() ?? ''),
      mimeType: json['mime_type'] as String?,
      uploadedBy: json['uploaded_by'] as String?,
      studentId: parsedStudentId,
      studentName: parsedStudentName,
      studentCode: parsedStudentCode,
      groupId: parsedGroupId,
      groupName: parsedGroupName,
      groupClassName: parsedGroupClassName,
      targetStudents: parsedTargetStudents,
      attachments: parsedAttachments,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'school_id': schoolId,
      'class_id': classId,
      'title': title,
      'description': description,
      'category': category,
      'semester': semester,
      'file_url': fileUrl,
      'file_name': fileName,
      'file_size': fileSize,
      'mime_type': mimeType,
      'uploaded_by': uploadedBy,
      'attachments': attachments.map((a) => a.toJson()).toList(),
      'created_at': createdAt.toIso8601String(),
    };
  }

  int get effectiveSemester {
    if (semester != null && semester! > 0) return semester!;
    final lower = title.toLowerCase();
    if (lower.contains('s1') || lower.contains('semestre 1') || lower.contains('semester 1')) return 1;
    if (lower.contains('s2') || lower.contains('semestre 2') || lower.contains('semester 2')) return 2;
    if (lower.contains('s3') || lower.contains('semestre 3') || lower.contains('semester 3')) return 3;
    if (lower.contains('s4') || lower.contains('semestre 4') || lower.contains('semester 4')) return 4;
    if (createdAt.month >= 9 || createdAt.month == 1) return 1;
    if (createdAt.month >= 2 && createdAt.month <= 6) return 2;
    return 1;
  }

  /// User-facing description with internal admin metadata tags stripped.
  String? get cleanDescription {
    if (description == null) return null;
    final cleaned = description!.replaceAll(_allMetaTagsRegex, '').trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  /// Enforces per-student, multi-student group, academic class-group,
  /// per-class, or school-wide visibility rules:
  /// - Dedicated `[Students: ...]` or `[Student: id|...]` doc -> only those students see it
  /// - Academic group doc (`[Group: groupId|...]`) -> only students enrolled in that group see it
  /// - Class doc (`classId != null`) -> only students in that class see it
  /// - Otherwise -> school-wide document visible to all students in the school
  bool isVisibleToStudent({String? userId, String? classId, String? groupId}) {
    if (targetStudents.isNotEmpty || (studentId != null && studentId!.isNotEmpty)) {
      if (userId == null || userId.isEmpty) return false;
      if (studentId == userId) return true;
      return targetStudents.any((s) => s.id == userId);
    }
    if (this.groupId != null && this.groupId!.isNotEmpty) {
      return groupId != null && groupId == this.groupId;
    }
    if (this.classId != null && this.classId!.isNotEmpty) {
      return classId != null && classId == this.classId;
    }
    return true;
  }

  /// Whether the document belongs to [selectedSemesterNumber].
  /// Docs explicitly tagged (or titled) with a semester match strictly;
  /// completely untagged docs remain accessible in any semester view.
  bool matchesSemester(int selectedSemesterNumber) {
    if (semester != null && semester! > 0) {
      return semester == selectedSemesterNumber;
    }
    final lower = title.toLowerCase();
    if (lower.contains('s1') ||
        lower.contains('semestre 1') ||
        lower.contains('semester 1') ||
        lower.contains('trimestre 1')) {
      return selectedSemesterNumber == 1;
    }
    if (lower.contains('s2') ||
        lower.contains('semestre 2') ||
        lower.contains('semester 2') ||
        lower.contains('trimestre 2')) {
      return selectedSemesterNumber == 2;
    }
    if (lower.contains('s3') ||
        lower.contains('semestre 3') ||
        lower.contains('semester 3') ||
        lower.contains('trimestre 3')) {
      return selectedSemesterNumber == 3;
    }
    return true;
  }

  List<DocumentAttachment> get effectiveAttachments {
    if (attachments.isNotEmpty) return attachments;
    if (fileUrl.isNotEmpty) {
      return [
        DocumentAttachment(
          fileUrl: fileUrl,
          fileName: fileName,
          fileSize: fileSize,
          mimeType: mimeType,
        ),
      ];
    }
    return const [];
  }

  List<String> get allDocumentIds => siblingIds.isNotEmpty ? siblingIds : [id];

  DocumentModel copyWith({
    List<DocumentAttachment>? attachments,
    List<String>? siblingIds,
  }) {
    return DocumentModel(
      id: id,
      schoolId: schoolId,
      classId: classId,
      title: title,
      description: description,
      category: category,
      semester: semester,
      fileUrl: fileUrl,
      fileName: fileName,
      fileSize: fileSize,
      mimeType: mimeType,
      uploadedBy: uploadedBy,
      studentId: studentId,
      studentName: studentName,
      studentCode: studentCode,
      groupId: groupId,
      groupName: groupName,
      groupClassName: groupClassName,
      targetStudents: targetStudents,
      attachments: attachments ?? this.attachments,
      siblingIds: siblingIds ?? this.siblingIds,
      createdAt: createdAt,
    );
  }

  /// Merges any legacy multi-file rows uploaded as "Title (1/N)", "Title (2/N)"
  /// into a single card while leaving modern single-row JSONB documents intact.
  static List<DocumentModel> groupLegacyBatches(List<DocumentModel> docs) {
    if (docs.length <= 1) return docs;
    final output = <DocumentModel>[];
    final keyToIndex = <String, int>{};

    for (final doc in docs) {
      final info = doc.batchInfo;
      if (info == null || (info['total'] ?? 0) <= 1 || doc.attachments.length > 1) {
        output.add(doc);
        continue;
      }

      final bucket = doc.createdAt.toUtc().millisecondsSinceEpoch ~/ 120000;
      final key =
          '${doc.schoolId}|${doc.classId ?? ''}|${doc.category}|${doc.displayTitle.toLowerCase()}|$bucket|${info['total']}';
      final existingIdx = keyToIndex[key];
      if (existingIdx == null) {
        keyToIndex[key] = output.length;
        output.add(
          doc.copyWith(
            attachments: doc.effectiveAttachments,
            siblingIds: [doc.id],
          ),
        );
      } else {
        final existing = output[existingIdx];
        final seenUrls = existing.effectiveAttachments.map((a) => a.fileUrl).toSet();
        final mergedAttachments = List<DocumentAttachment>.from(
          existing.effectiveAttachments,
        );
        for (final att in doc.effectiveAttachments) {
          if (att.fileUrl.isNotEmpty && seenUrls.add(att.fileUrl)) {
            mergedAttachments.add(att);
          }
        }
        final mergedIds = List<String>.from(existing.allDocumentIds);
        if (!mergedIds.contains(doc.id)) mergedIds.add(doc.id);
        output[existingIdx] = existing.copyWith(
          attachments: mergedAttachments,
          siblingIds: mergedIds,
        );
      }
    }
    return output;
  }

  String displayCategory([AppLocalizations? l10n]) => DocumentTypeHelper.getLabel(category, l10n);

  String get displayFileSize {
    if (fileSize == null) return '';
    if (fileSize! < 1024) return '$fileSize B';
    if (fileSize! < 1024 * 1024) return '${(fileSize! / 1024).toStringAsFixed(1)} KB';
    return '${(fileSize! / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static final RegExp _batchRegex = RegExp(r'\s*\((\d+)\s*\/\s*(\d+)\)\s*$');

  /// If part of a multi-document upload, returns a map with index and total:
  /// e.g. {'index': 2, 'total': 2}
  Map<String, int>? get batchInfo {
    final match = _batchRegex.firstMatch(title.trim());
    if (match != null) {
      final idx = int.tryParse(match.group(1) ?? '');
      final tot = int.tryParse(match.group(2) ?? '');
      if (idx != null && tot != null) {
        return {'index': idx, 'total': tot};
      }
    }
    return null;
  }

  /// Title without batch suffix (e.g. "Devoir Math" from "Devoir Math (2/2)")
  String get displayTitle {
    final trimmed = title.trim();
    final match = _batchRegex.firstMatch(trimmed);
    if (match != null) {
      final clean = trimmed.substring(0, match.start).trim();
      if (clean.isNotEmpty) return clean;
    }
    return trimmed;
  }

  String get fileExtension {
    final lowerName = fileName.toLowerCase();
    if (lowerName.contains('.')) {
      return lowerName.split('.').last.toUpperCase();
    }
    if (mimeType != null && mimeType!.contains('/')) {
      return mimeType!.split('/').last.toUpperCase();
    }
    return 'DOC';
  }

  bool get isPdf {
    final lowerName = fileName.toLowerCase();
    return mimeType == 'application/pdf' || lowerName.endsWith('.pdf');
  }

  bool get isImage {
    final lowerName = fileName.toLowerCase();
    return (mimeType?.startsWith('image/') ?? false) ||
        lowerName.endsWith('.png') ||
        lowerName.endsWith('.jpg') ||
        lowerName.endsWith('.jpeg') ||
        lowerName.endsWith('.webp') ||
        lowerName.endsWith('.gif');
  }
}
