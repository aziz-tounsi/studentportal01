import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/config/supabase_config.dart';
import '../../core/config/school_context.dart';
import 'auth_provider.dart';

class AcademicDocumentType {
  static const Map<String, String> types = {
    'administrative': 'Administratif',
    'attestation': 'Attestation de scolarité',
    'releve_notes': 'Relevé de notes',
    'certificat': 'Certificat d\'inscription',
    'carte_etudiant': 'Carte d\'étudiant',
    'exams': 'Examens & Évaluations',
    'planning': 'Emploi du temps & Planning',
    'courses': 'Supports de cours & Syllabus',
    'stage_pfe': 'Convention de stage / PFE',
    'reglement': 'Règlement intérieur',
    'other': 'Autre document',
  };

  static String getLabel(String? category) {
    if (category == null || category.isEmpty || category == 'all') {
      return 'Tous les types';
    }
    return types[category] ?? (category[0].toUpperCase() + category.substring(1));
  }

  static String toDbCategory(String uiType) {
    switch (uiType) {
      case 'courses':
      case 'stage_pfe':
        return 'courses';
      case 'exams':
        return 'exams';
      case 'administrative':
      case 'attestation':
      case 'releve_notes':
      case 'certificat':
      case 'carte_etudiant':
      case 'reglement':
        return 'administrative';
      default:
        return 'other';
    }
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
        : 'Étudiant';
    final code = parts.length > 2 && parts[2].trim().isNotEmpty
        ? parts[2].trim()
        : null;
    return DocumentRecipientStudent(id: id, name: name, code: code);
  }
}

class DocumentAttachmentItem {
  final String fileUrl;
  final String? fileName;
  final int? fileSize;
  final String? mimeType;

  const DocumentAttachmentItem({
    required this.fileUrl,
    this.fileName,
    this.fileSize,
    this.mimeType,
  });

  bool get isImage => isDocumentImageAttachment(
        fileName: fileName,
        mimeType: mimeType,
        fileUrl: fileUrl,
      );

  factory DocumentAttachmentItem.fromJson(Map<String, dynamic> json) {
    return DocumentAttachmentItem(
      fileUrl: json['file_url']?.toString() ?? '',
      fileName: json['file_name']?.toString(),
      fileSize: json['file_size'] is int
          ? json['file_size'] as int
          : int.tryParse(json['file_size']?.toString() ?? ''),
      mimeType: json['mime_type']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'file_url': fileUrl,
    if (fileName != null) 'file_name': fileName,
    if (fileSize != null) 'file_size': fileSize,
    if (mimeType != null) 'mime_type': mimeType,
  };
}

const Set<String> _documentImageExtensions = {
  'png',
  'jpg',
  'jpeg',
  'webp',
  'gif',
  'bmp',
  'heic',
  'heif',
  'svg',
};

/// Returns true when the attachment represents an image/photo by MIME type or extension.
bool isDocumentImageAttachment({
  String? fileName,
  String? mimeType,
  String? fileUrl,
}) {
  final mime = (mimeType ?? '').trim().toLowerCase();
  if (mime.startsWith('image/')) return true;

  for (final candidate in [fileName, fileUrl]) {
    if (candidate == null || candidate.trim().isEmpty) continue;
    final clean = candidate.split('?').first.split('#').first.toLowerCase();
    final dotIdx = clean.lastIndexOf('.');
    if (dotIdx != -1 && dotIdx < clean.length - 1) {
      final ext = clean.substring(dotIdx + 1);
      if (_documentImageExtensions.contains(ext)) return true;
    }
  }
  return false;
}

/// Generates a clear French document title summarizing attached photos and files
/// when an admin leaves the optional title blank.
String generateAutoDocumentTitle(List<DocumentAttachmentItem> items) {
  var photoCount = 0;
  var fileCount = 0;
  for (final item in items) {
    if (item.isImage) {
      photoCount++;
    } else {
      fileCount++;
    }
  }

  if (photoCount > 0 && fileCount == 0) {
    return photoCount == 1 ? '1 photo reçue' : '$photoCount photos reçues';
  }
  if (fileCount > 0 && photoCount == 0) {
    return fileCount == 1 ? '1 fichier reçu' : '$fileCount fichiers reçus';
  }
  if (photoCount > 0 && fileCount > 0) {
    final photoPart = photoCount == 1 ? '1 photo' : '$photoCount photos';
    final filePart = fileCount == 1 ? '1 fichier' : '$fileCount fichiers';
    return '$photoPart et $filePart reçus';
  }
  return 'Document reçu';
}

class Document {
  final String id;
  final String schoolId;
  final String? classId;
  final String title;
  final String? description;
  final String category;
  final int semester;
  final String fileUrl;
  final String? fileName;
  final int? fileSize;
  final String? mimeType;
  final String? fileType;
  final DateTime createdAt;
  final String? className;

  // Dedicated student / multi-student / class-group metadata
  final String? studentId;
  final String? studentName;
  final String? studentCode;
  final String? groupId;
  final String? groupName;
  final String? groupClassName;
  final List<DocumentRecipientStudent> targetStudents;
  final List<DocumentAttachmentItem> attachments;

  Document({
    required this.id,
    required this.schoolId,
    this.classId,
    required this.title,
    this.description,
    this.category = 'administrative',
    this.semester = 1,
    required this.fileUrl,
    this.fileName,
    this.fileSize,
    this.mimeType,
    this.fileType,
    required this.createdAt,
    this.className,
    this.studentId,
    this.studentName,
    this.studentCode,
    this.groupId,
    this.groupName,
    this.groupClassName,
    this.targetStudents = const [],
    this.attachments = const [],
  });

  Document copyWith({
    String? id,
    String? schoolId,
    String? classId,
    String? title,
    String? description,
    String? category,
    int? semester,
    String? fileUrl,
    String? fileName,
    int? fileSize,
    String? mimeType,
    String? fileType,
    DateTime? createdAt,
    String? className,
    String? studentId,
    String? studentName,
    String? studentCode,
    String? groupId,
    String? groupName,
    String? groupClassName,
    List<DocumentRecipientStudent>? targetStudents,
    List<DocumentAttachmentItem>? attachments,
  }) => Document(
    id: id ?? this.id,
    schoolId: schoolId ?? this.schoolId,
    classId: classId ?? this.classId,
    title: title ?? this.title,
    description: description ?? this.description,
    category: category ?? this.category,
    semester: semester ?? this.semester,
    fileUrl: fileUrl ?? this.fileUrl,
    fileName: fileName ?? this.fileName,
    fileSize: fileSize ?? this.fileSize,
    mimeType: mimeType ?? this.mimeType,
    fileType: fileType ?? this.fileType,
    createdAt: createdAt ?? this.createdAt,
    className: className ?? this.className,
    studentId: studentId ?? this.studentId,
    studentName: studentName ?? this.studentName,
    studentCode: studentCode ?? this.studentCode,
    groupId: groupId ?? this.groupId,
    groupName: groupName ?? this.groupName,
    groupClassName: groupClassName ?? this.groupClassName,
    targetStudents: targetStudents ?? this.targetStudents,
    attachments: attachments ?? this.attachments,
  );

  bool get isMultiStudent => targetStudents.length > 1;
  bool get isGroupDedicated => groupId != null && groupId!.isNotEmpty;
  bool get isStudentDedicated =>
      !isMultiStudent && studentId != null && studentId!.isNotEmpty;

  String get targetLabel {
    if (isMultiStudent) {
      return 'Groupe (${targetStudents.length} élèves)';
    }
    if (isStudentDedicated) {
      return studentName ?? 'Étudiant';
    }
    if (isGroupDedicated) {
      final cls = className ?? groupClassName;
      return cls != null && cls.isNotEmpty
          ? '$cls • ${groupName ?? 'Groupe'}'
          : (groupName ?? 'Groupe');
    }
    if (className != null && className!.isNotEmpty) {
      return className!;
    }
    return 'Toute l\'école';
  }

  String get cleanDescription {
    if (description == null) return '';
    var text = description!;
    text = text.replaceAll(RegExp(r'\[Semestre:\s*\d+\]'), '');
    text = text.replaceAll(RegExp(r'\[Student:\s*[^\]]+\]'), '');
    text = text.replaceAll(RegExp(r'\[Students:\s*[^\]]+\]'), '');
    text = text.replaceAll(RegExp(r'\[Group:\s*[^\]]+\]'), '');
    text = text.replaceAll(RegExp(r'\[Type:\s*[^\]]+\]'), '');
    return text.trim();
  }

  factory Document.fromJson(Map<String, dynamic> json) {
    final rawDesc = json['description']?.toString() ?? '';

    // Parse semester from description or title or fallback to 1
    int sem = 1;
    final semMatch = RegExp(r'\[Semestre:\s*(\d+)\]').firstMatch(rawDesc);
    if (semMatch != null) {
      sem = int.tryParse(semMatch.group(1) ?? '1') ?? 1;
    } else {
      final titleMatch = RegExp(r'\b(?:S|Semestre\s*)(\d+)\b', caseSensitive: false).firstMatch(json['title']?.toString() ?? '');
      if (titleMatch != null) {
        sem = int.tryParse(titleMatch.group(1) ?? '1') ?? 1;
      }
    }

    // Parse multi-student list: [Students: id|name|code;;id2|name2|code2]
    final targetStudents = <DocumentRecipientStudent>[];
    final multiMatch = RegExp(r'\[Students:\s*([^\]]+)\]').firstMatch(rawDesc);
    if (multiMatch != null) {
      for (final rawEntry in (multiMatch.group(1) ?? '').split(';;')) {
        final parsed = DocumentRecipientStudent.tryParse(rawEntry);
        if (parsed != null && !targetStudents.any((s) => s.id == parsed.id)) {
          targetStudents.add(parsed);
        }
      }
    }

    // Parse single student metadata: [Student: id | name | code]
    String? sId;
    String? sName;
    String? sCode;
    final studMatch = RegExp(r'\[Student:\s*([^\|\]]+)\|?([^\|\]]*)\|?([^\]]*)\]').firstMatch(rawDesc);
    if (studMatch != null) {
      sId = studMatch.group(1)?.trim();
      sName = studMatch.group(2)?.trim();
      sCode = studMatch.group(3)?.trim();
      if (sName != null && sName.isEmpty) sName = null;
      if (sCode != null && sCode.isEmpty) sCode = null;
      if (sId != null && sId.isNotEmpty && !targetStudents.any((s) => s.id == sId)) {
        targetStudents.insert(
          0,
          DocumentRecipientStudent(id: sId, name: sName ?? 'Étudiant', code: sCode),
        );
      }
    } else if (targetStudents.length == 1) {
      sId = targetStudents.first.id;
      sName = targetStudents.first.name;
      sCode = targetStudents.first.code;
    }

    // Parse academic class group: [Group: groupId|groupName|className]
    String? gId;
    String? gName;
    String? gClassName;
    final groupMatch = RegExp(r'\[Group:\s*([^\|\]]+)\|?([^\|\]]*)\|?([^\]]*)\]').firstMatch(rawDesc);
    if (groupMatch != null) {
      gId = groupMatch.group(1)?.trim();
      gName = groupMatch.group(2)?.trim();
      gClassName = groupMatch.group(3)?.trim();
      if (gId != null && gId.isEmpty) gId = null;
      if (gName != null && gName.isEmpty) gName = null;
      if (gClassName != null && gClassName.isEmpty) gClassName = null;
    }

    // Parse custom UI type tag: [Type: specific_type]
    String? parsedUiType;
    final typeMatch = RegExp(r'\[Type:\s*([^\]]+)\]').firstMatch(rawDesc);
    if (typeMatch != null) {
      parsedUiType = typeMatch.group(1)?.trim();
    }

    final rawFileName = json['file_name']?.toString() ?? json['file_url']?.toString().split('/').last ?? '';
    final fileUrlStr = json['file_url']?.toString() ?? '';
    final parsedFileSize = json['file_size'] is int
        ? json['file_size'] as int
        : int.tryParse(json['file_size']?.toString() ?? '');
    final parsedMimeType = json['mime_type']?.toString();
    String? ext;
    if (rawFileName.contains('.')) {
      ext = rawFileName.split('.').last.toUpperCase();
    }

    final parsedAttachments = <DocumentAttachmentItem>[];
    final rawAttachments = json['attachments'];
    if (rawAttachments is List) {
      for (final item in rawAttachments) {
        if (item is Map) {
          final parsed = DocumentAttachmentItem.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (parsed.fileUrl.isNotEmpty) {
            parsedAttachments.add(parsed);
          }
        }
      }
    }
    if (parsedAttachments.isEmpty && fileUrlStr.isNotEmpty) {
      parsedAttachments.add(
        DocumentAttachmentItem(
          fileUrl: fileUrlStr,
          fileName: rawFileName,
          fileSize: parsedFileSize,
          mimeType: parsedMimeType,
        ),
      );
    }

    return Document(
      id: json['id']?.toString() ?? '',
      schoolId: json['school_id']?.toString() ?? '',
      classId: json['class_id']?.toString(),
      title: json['title']?.toString() ?? '',
      description: rawDesc,
      category: parsedUiType ?? json['category']?.toString() ?? 'administrative',
      semester: sem,
      fileUrl: fileUrlStr,
      fileName: rawFileName,
      fileSize: parsedFileSize,
      mimeType: parsedMimeType,
      fileType: ext ?? 'PDF',
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ?? DateTime.now(),
      className: json['classes']?['name']?.toString() ?? gClassName,
      studentId: sId,
      studentName: sName,
      studentCode: sCode,
      groupId: gId,
      groupName: gName,
      groupClassName: gClassName,
      targetStudents: targetStudents,
      attachments: parsedAttachments,
    );
  }
}

class DocumentsState {
  final List<Document> documents;
  DocumentsState({this.documents = const []});

  DocumentsState copyWith({List<Document>? documents}) =>
    DocumentsState(documents: documents ?? this.documents);
}

class DocumentsNotifier extends AsyncNotifier<DocumentsState> {
  @override
  Future<DocumentsState> build() async {
    final tenant = ref.watch(authTenantProvider);
    if (!tenant.isAuthenticated || tenant.schoolId == null) {
      return DocumentsState();
    }
    return _load();
  }

  Future<DocumentsState> _load() async {
    final supabase = SupabaseConfig.client;
    final user = supabase.auth.currentUser;
    if (user == null) throw Exception('Non connecte');

    final schoolId = await SchoolContext.resolveSchoolId(supabase, ref);
    final data = await supabase
        .from('documents')
        .select('*, classes(name)')
        .eq('school_id', schoolId)
        .order('created_at', ascending: false);

    return DocumentsState(documents: (data as List).map((e) => Document.fromJson(e)).toList());
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future;
  }

  static String formatDescription({
    String? userDescription,
    required int semester,
    String? uiType,
    String? studentId,
    String? studentName,
    String? studentCode,
    String? groupId,
    String? groupName,
    String? groupClassName,
    List<DocumentRecipientStudent>? students,
  }) {
    final buffer = StringBuffer(userDescription?.trim() ?? '');
    buffer.write('\n[Semestre: $semester]');
    if (uiType != null && uiType.isNotEmpty) {
      buffer.write(' [Type: $uiType]');
    }
    if (students != null && students.length > 1) {
      final encoded = students.map((s) => s.serialize()).join(';;');
      buffer.write(' [Students: $encoded]');
    } else if (students != null && students.length == 1) {
      final s = students.first;
      buffer.write(' [Student: ${s.serialize()}]');
    } else if (studentId != null && studentId.isNotEmpty) {
      buffer.write(' [Student: $studentId|${studentName ?? ''}|${studentCode ?? ''}]');
    } else if (groupId != null && groupId.isNotEmpty) {
      buffer.write(' [Group: $groupId|${groupName ?? ''}|${groupClassName ?? ''}]');
    }
    return buffer.toString().trim();
  }

  Future<void> create({
    required String title,
    String? description,
    required String fileUrl,
    String? fileName,
    int? fileSize,
    String? mimeType,
    String? classId,
    String category = 'administrative',
    int semester = 1,
    String? studentId,
    String? studentName,
    String? studentCode,
    String? groupId,
    String? groupName,
    String? groupClassName,
    List<DocumentRecipientStudent>? students,
    List<DocumentAttachmentItem>? attachments,
  }) async {
    final supabase = SupabaseConfig.client;
    final user = supabase.auth.currentUser;
    if (user == null) throw Exception('Non connecté');

    final profile = await supabase
        .from('users')
        .select('school_id')
        .eq('id', user.id)
        .single();
    final dbCategory = AcademicDocumentType.toDbCategory(category);
    final formattedDesc = formatDescription(
      userDescription: description,
      semester: semester,
      uiType: category,
      studentId: studentId,
      studentName: studentName,
      studentCode: studentCode,
      groupId: groupId,
      groupName: groupName,
      groupClassName: groupClassName,
      students: students,
    );

    final effectiveAttachments =
        (attachments != null && attachments.isNotEmpty)
            ? attachments
            : [
                DocumentAttachmentItem(
                  fileUrl: fileUrl,
                  fileName: fileName ?? title,
                  fileSize: fileSize,
                  mimeType: mimeType ?? 'application/pdf',
                ),
              ];
    final resolvedTitle = title.trim().isNotEmpty
        ? title.trim()
        : generateAutoDocumentTitle(effectiveAttachments);

    final inserted = await supabase
        .from('documents')
        .insert({
          'school_id': profile['school_id'],
          'class_id': classId,
          'title': resolvedTitle,
          'description': formattedDesc,
          'file_url': fileUrl,
          'file_name': fileName ?? resolvedTitle,
          'file_size': fileSize,
          'mime_type': mimeType ?? 'application/pdf',
          'category': dbCategory,
          'uploaded_by': user.id,
          'attachments': effectiveAttachments.map((a) => a.toJson()).toList(),
        })
        .select('id');

    if ((inserted as List).isEmpty) {
      throw Exception('You do not have permission to create this document.');
    }
    state = AsyncData(await _load());
  }

  Future<void> createMultiple({
    required List<({
      String title,
      String fileUrl,
      String? fileName,
      int? fileSize,
      String? mimeType,
    })> files,
    String? description,
    String? classId,
    String category = 'administrative',
    int semester = 1,
    String? studentId,
    String? studentName,
    String? studentCode,
    String? groupId,
    String? groupName,
    String? groupClassName,
    List<DocumentRecipientStudent>? students,
  }) async {
    if (files.isEmpty) return;
    final cleanTitle = files.first.title
        .replaceFirst(RegExp(r'\s*\(\d+/\d+\)\s*$'), '')
        .trim();
    await create(
      title: cleanTitle.isEmpty ? files.first.title : cleanTitle,
      description: description,
      fileUrl: files.first.fileUrl,
      fileName: files.first.fileName,
      fileSize: files.first.fileSize,
      mimeType: files.first.mimeType,
      classId: classId,
      category: category,
      semester: semester,
      studentId: studentId,
      studentName: studentName,
      studentCode: studentCode,
      groupId: groupId,
      groupName: groupName,
      groupClassName: groupClassName,
      students: students,
      attachments: files
          .map(
            (f) => DocumentAttachmentItem(
              fileUrl: f.fileUrl,
              fileName: f.fileName,
              fileSize: f.fileSize,
              mimeType: f.mimeType ?? 'application/pdf',
            ),
          )
          .toList(),
    );
  }

  Future<void> updateDocument({
    required String id,
    required String title,
    String? description,
    required String fileUrl,
    String? fileName,
    int? fileSize,
    String? mimeType,
    String? classId,
    String category = 'administrative',
    int semester = 1,
    String? studentId,
    String? studentName,
    String? studentCode,
    String? groupId,
    String? groupName,
    String? groupClassName,
    List<DocumentRecipientStudent>? students,
    List<DocumentAttachmentItem>? attachments,
  }) async {
    final supabase = SupabaseConfig.client;
    final dbCategory = AcademicDocumentType.toDbCategory(category);
    final formattedDesc = formatDescription(
      userDescription: description,
      semester: semester,
      uiType: category,
      studentId: studentId,
      studentName: studentName,
      studentCode: studentCode,
      groupId: groupId,
      groupName: groupName,
      groupClassName: groupClassName,
      students: students,
    );

    final effectiveStudents = students ??
        (studentId != null && studentId.isNotEmpty
            ? [
                DocumentRecipientStudent(
                  id: studentId,
                  name: studentName ?? 'Élève',
                  code: studentCode,
                ),
              ]
            : const <DocumentRecipientStudent>[]);

    final effectiveAttachments =
        (attachments != null && attachments.isNotEmpty)
            ? attachments
            : [
                DocumentAttachmentItem(
                  fileUrl: fileUrl,
                  fileName: fileName ?? title,
                  fileSize: fileSize,
                  mimeType: mimeType ?? 'application/pdf',
                ),
              ];
    final resolvedTitle = title.trim().isNotEmpty
        ? title.trim()
        : generateAutoDocumentTitle(effectiveAttachments);

    final previous = state.value;
    state.whenData((s) {
      final updatedList = s.documents.map((doc) {
        if (doc.id == id) {
          return Document(
            id: doc.id,
            schoolId: doc.schoolId,
            classId: classId,
            title: resolvedTitle,
            description: formattedDesc,
            category: category,
            semester: semester,
            fileUrl: fileUrl,
            fileName: fileName ?? doc.fileName,
            fileSize: fileSize ?? doc.fileSize,
            mimeType: mimeType ?? doc.mimeType,
            fileType: doc.fileType,
            createdAt: doc.createdAt,
            className: classId == null ? groupClassName : doc.className,
            studentId: studentId,
            studentName: studentName,
            studentCode: studentCode,
            groupId: groupId,
            groupName: groupName,
            groupClassName: groupClassName,
            targetStudents: effectiveStudents,
            attachments: effectiveAttachments,
          );
        }
        return doc;
      }).toList();
      state = AsyncData(s.copyWith(documents: updatedList));
    });

    try {
      final updated = await supabase
          .from('documents')
          .update({
            'class_id': classId,
            'title': resolvedTitle,
            'description': formattedDesc,
            'file_url': fileUrl,
            'category': dbCategory,
            if (fileName != null && fileName.isNotEmpty) 'file_name': fileName,
            'file_size': fileSize,
            'mime_type': mimeType,
            'attachments': effectiveAttachments.map((a) => a.toJson()).toList(),
          })
          .eq('id', id)
          .select('id');

      if ((updated as List).isEmpty) {
        throw Exception(
          'You do not have permission to modify this document, or it no longer exists.',
        );
      }
      state = AsyncData(await _load());
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> delete(String id) async {
    final previous = state.value;
    state.whenData((s) {
      final updated = s.documents.where((doc) => doc.id != id).toList();
      state = AsyncData(s.copyWith(documents: updated));
    });

    try {
      final schoolId = ref.read(authTenantProvider).schoolId;
      if (schoolId == null || schoolId.isEmpty) {
        throw Exception('Établissement non disponible');
      }
      await SupabaseConfig.client
          .from('documents')
          .delete()
          .eq('id', id)
          .eq('school_id', schoolId);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> bulkDelete(List<String> ids) async {
    if (ids.isEmpty) return;
    final previous = state.value;
    final idSet = ids.toSet();
    state.whenData((s) {
      final updated = s.documents.where((doc) => !idSet.contains(doc.id)).toList();
      state = AsyncData(s.copyWith(documents: updated));
    });

    try {
      final schoolId = ref.read(authTenantProvider).schoolId;
      if (schoolId == null || schoolId.isEmpty) {
        throw Exception('Établissement non disponible');
      }
      await SupabaseConfig.client
          .from('documents')
          .delete()
          .eq('school_id', schoolId)
          .filter('id', 'in', ids);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }
}

final documentsProvider = AsyncNotifierProvider<DocumentsNotifier, DocumentsState>(DocumentsNotifier.new);