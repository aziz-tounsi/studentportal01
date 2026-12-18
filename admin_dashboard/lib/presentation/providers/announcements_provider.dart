import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FileOptions;
import '../../core/config/supabase_config.dart';
import '../../core/config/school_context.dart';
import '../../core/utils/error_messages.dart';
import '../../core/utils/niveau_helper.dart';
import '../../core/utils/school_niveaux_scope.dart';
import '../../models/announcement_model.dart';
export '../../models/announcement_model.dart' show isAnnouncementImageFile;
import '../../repositories/announcement_repository.dart';
import 'auth_provider.dart';

class AnnouncementModel {
  final String id;
  final String title;
  final String content;
  final String? targetRole;
  final String? targetClassId;
  final bool isPinned;
  final bool isImportant;
  final String scope;
  final DateTime createdAt;
  final String? authorName;
  final String announcementType;
  final String senderType;
  final String? senderLabel;
  final String? senderAvatarText;
  final bool hasAttachment;
  final String? className;
  final Map<String, dynamic> payload;

  String? get targetStudentId =>
      payload['target_student_id']?.toString() ??
      payload['student_id']?.toString();

  AnnouncementModel({
    required this.id,
    required this.title,
    required this.content,
    this.targetRole,
    this.targetClassId,
    this.isPinned = false,
    this.isImportant = false,
    this.scope = 'global',
    required this.createdAt,
    this.authorName,
    this.announcementType = 'general',
    this.senderType = 'administration',
    this.senderLabel,
    this.senderAvatarText,
    this.hasAttachment = false,
    this.className,
    this.payload = const {},
  });

  AnnouncementModel copyWith({
    String? id,
    String? title,
    String? content,
    String? targetRole,
    String? targetClassId,
    bool? isPinned,
    bool? isImportant,
    String? scope,
    DateTime? createdAt,
    String? authorName,
    String? announcementType,
    String? senderType,
    String? senderLabel,
    String? senderAvatarText,
    bool? hasAttachment,
    String? className,
    Map<String, dynamic>? payload,
  }) => AnnouncementModel(
    id: id ?? this.id,
    title: title ?? this.title,
    content: content ?? this.content,
    targetRole: targetRole ?? this.targetRole,
    targetClassId: targetClassId ?? this.targetClassId,
    isPinned: isPinned ?? this.isPinned,
    isImportant: isImportant ?? this.isImportant,
    scope: scope ?? this.scope,
    createdAt: createdAt ?? this.createdAt,
    authorName: authorName ?? this.authorName,
    announcementType: announcementType ?? this.announcementType,
    senderType: senderType ?? this.senderType,
    senderLabel: senderLabel ?? this.senderLabel,
    senderAvatarText: senderAvatarText ?? this.senderAvatarText,
    hasAttachment: hasAttachment ?? this.hasAttachment,
    className: className ?? this.className,
    payload: payload ?? this.payload,
  );

  factory AnnouncementModel.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic> payload = const {};
    if (json['payload'] is Map) {
      payload = Map<String, dynamic>.from(json['payload'] as Map);
    } else if (json['payload'] is String && (json['payload'] as String).isNotEmpty) {
      try {
        final decoded = jsonDecode(json['payload'] as String);
        if (decoded is Map) {
          payload = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }

    final bodyStr = (json['body'] ?? json['content'] ?? '').toString();
    final isStudent = json['scope']?.toString() == 'student' ||
        payload['scope']?.toString() == 'student' ||
        payload['target_student_id'] != null ||
        json['target_student_id'] != null ||
        bodyStr.startsWith('**@');
    final resolvedScope = isStudent ? 'student' : (json['scope']?.toString() ?? 'global');

    return AnnouncementModel(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      content: (json['body'] ?? json['content'] ?? '').toString(),
      targetRole: json['target_role']?.toString(),
      targetClassId:
          json['class_id']?.toString() ?? json['target_class_id']?.toString(),
      isPinned: json['is_pinned'] == true,
      isImportant: json['is_important'] == true,
      scope: resolvedScope,
      createdAt:
          DateTime.tryParse(
            json['created_at']?.toString() ??
                json['published_at']?.toString() ??
                '',
          ) ??
          DateTime.now(),
      authorName:
          json['users']?['full_name']?.toString() ??
          json['sender_label']?.toString(),
      announcementType: json['announcement_type']?.toString() ?? 'general',
      senderType: json['sender_type']?.toString() ?? 'administration',
      senderLabel: json['sender_label']?.toString(),
      senderAvatarText: json['sender_avatar_text']?.toString(),
      hasAttachment: json['has_attachment'] == true,
      className: json['class_name']?.toString() ??
          (json['classes'] is Map
              ? (json['classes'] as Map)['name']?.toString()
              : null),
      payload: payload,
    );
  }

  Announcement toAnnouncement() => Announcement(
    id: id,
    scope: scope == 'class'
        ? AnnouncementScope.classScope
        : AnnouncementScope.global,
    title: title,
    body: content,
    isPinned: isPinned,
    isImportant: isImportant,
    classId: targetClassId,
    createdAt: createdAt,
    payload: payload,
  );
}

class AnnouncementsState {
  final List<AnnouncementModel> announcements;
  final String searchQuery;
  AnnouncementsState({this.announcements = const [], this.searchQuery = ''});

  List<AnnouncementModel> get filtered => searchQuery.isEmpty
      ? announcements
      : announcements
            .where(
              (a) => a.title.toLowerCase().contains(searchQuery.toLowerCase()),
            )
            .toList();

  AnnouncementsState copyWith({
    List<AnnouncementModel>? announcements,
    String? searchQuery,
  }) => AnnouncementsState(
    announcements: announcements ?? this.announcements,
    searchQuery: searchQuery ?? this.searchQuery,
  );

  /// Sorts announcements identically regardless of `isPinned` so pinned
  /// items behave as normal announcements in the Admin Dashboard lists.
  static void sortAnnouncements(List<AnnouncementModel> list, String sortKey) {
    list.sort((a, b) {
      final int cmp;
      switch (sortKey) {
        case 'date_asc':
          cmp = a.createdAt.compareTo(b.createdAt);
          break;
        case 'title_asc':
          cmp = a.title.toLowerCase().compareTo(b.title.toLowerCase());
          break;
        case 'title_desc':
          cmp = b.title.toLowerCase().compareTo(a.title.toLowerCase());
          break;
        case 'type_asc':
          cmp = a.announcementType.compareTo(b.announcementType);
          break;
        case 'date_desc':
        default:
          cmp = b.createdAt.compareTo(a.createdAt);
          break;
      }
      if (cmp != 0) return cmp;
      final dCmp = b.createdAt.compareTo(a.createdAt);
      if (dCmp != 0) return dCmp;
      return a.id.compareTo(b.id);
    });
  }
}

class AnnouncementsNotifier extends AsyncNotifier<AnnouncementsState> {
  AnnouncementRepository? _repository;
  AnnouncementRepository get repository =>
      _repository ??= AnnouncementRepository();

  @override
  Future<AnnouncementsState> build() async {
    final tenant = ref.watch(authTenantProvider);
    if (!tenant.isAuthenticated || tenant.schoolId == null) {
      return AnnouncementsState();
    }
    return _load();
  }

  Future<AnnouncementsState> _load() async {
    final supabase = SupabaseConfig.client;
    final user = supabase.auth.currentUser;
    if (user == null) throw Exception('Non connecte');

    final schoolId = await SchoolContext.resolveSchoolIdNullable(supabase, ref);
    if (schoolId == null || schoolId.isEmpty) {
      return AnnouncementsState(announcements: []);
    }

    Future<List<dynamic>> loadClassAnnouncements() async {
      try {
        return await supabase
            .from('announcements_class')
            .select('*, classes(name)')
            .eq('school_id', schoolId)
            .order('published_at', ascending: false);
      } catch (_) {
        return await supabase
            .from('announcements_class')
            .select()
            .eq('school_id', schoolId)
            .order('published_at', ascending: false);
      }
    }

    final results = await Future.wait<List<dynamic>>([
      supabase
          .from('announcements_global')
          .select()
          .eq('school_id', schoolId)
          .order('published_at', ascending: false),
      loadClassAnnouncements(),
    ]);

    final globalData =
        results[0].whereType<Map>().where((e) => e['deleted_at'] == null);
    final classData =
        results[1].whereType<Map>().where((e) => e['deleted_at'] == null);

    final List<AnnouncementModel> announcements = [
      ...globalData.map(
        (e) => AnnouncementModel.fromJson(<String, dynamic>{
          ...Map<String, dynamic>.from(e),
          'scope': 'global',
        }),
      ),
      ...classData.map(
        (e) {
          final map = Map<String, dynamic>.from(e);
          final rawPayload = map['payload'];
          bool isStudent = false;
          if (rawPayload is Map && rawPayload['target_student_id'] != null) {
            isStudent = true;
          } else if (rawPayload is String &&
              rawPayload.contains('target_student_id')) {
            isStudent = true;
          } else if ((map['body']?.toString() ?? '').startsWith('**@')) {
            isStudent = true;
          }
          return AnnouncementModel.fromJson(<String, dynamic>{
            ...map,
            'scope': isStudent ? 'student' : 'class',
          });
        },
      ),
    ];

    announcements.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return AnnouncementsState(announcements: announcements);
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() => _load());
  }

  void setSearchQuery(String q) {
    state.whenData((c) => state = AsyncData(c.copyWith(searchQuery: q)));
  }

  Future<List<Map<String, dynamic>>> fetchClasses() async {
    final supabase = SupabaseConfig.client;
    final user = supabase.auth.currentUser;
    if (user == null) return [];

    try {
      final schoolId = await SchoolContext.resolveSchoolIdNullable(supabase, ref);
      if (schoolId == null) return [];

      final results = await Future.wait<List<dynamic>>([
        supabase
            .from('classes')
            .select('id, name, niveau_id')
            .eq('school_id', schoolId)
            .eq('is_active', true)
            .order('name'),
        supabase
            .from('niveaux')
            .select('id, code, name, cycle, display_order')
            .order('display_order'),
      ]);

      final classes = results[0].cast<Map<String, dynamic>>();
      final niveauxData = results[1];

      final niveauxMap = <String, Map<String, dynamic>>{};
      for (final n in niveauxData) {
        niveauxMap[n['id'] as String] = n as Map<String, dynamic>;
      }

      final studentCounts = <String, int>{};
      try {
        final stats = await supabase.rpc('get_class_stats');
        for (final row in (stats as List)) {
          final classId = row['class_id'] as String?;
          final count = (row['student_count'] as num?)?.toInt() ?? 0;
          if (classId != null) studentCounts[classId] = count;
        }
      } catch (e) {
        debugPrint('Error fetching class stats rpc: $e');
      }

      for (final c in classes) {
        final niveauId = c['niveau_id'] as String?;
        if (niveauId != null && niveauxMap.containsKey(niveauId)) {
          c['niveaux'] = niveauxMap[niveauId];
        }
        c['student_count'] = studentCounts[c['id'] as String] ?? 0;
      }

      classes.sort((a, b) {
        final niveauA = a['niveaux'] as Map<String, dynamic>?;
        final niveauB = b['niveaux'] as Map<String, dynamic>?;
        final sortA = getNiveauSortOrder(
          niveauA?['name']?.toString() ?? niveauA?['code']?.toString(),
        );
        final sortB = getNiveauSortOrder(
          niveauB?['name']?.toString() ?? niveauB?['code']?.toString(),
        );
        if (sortA != sortB) return sortA.compareTo(sortB);
        final orderA = niveauA?['display_order'] as int? ?? 999;
        final orderB = niveauB?['display_order'] as int? ?? 999;
        if (orderA != orderB) return orderA.compareTo(orderB);
        return (a['name'] as String? ?? '').compareTo(
          b['name'] as String? ?? '',
        );
      });

      return classes;
    } catch (e) {
      debugPrint('Error fetching classes: $e');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> fetchNiveaux() async {
    final supabase = SupabaseConfig.client;

    try {
      final schoolId = await SchoolContext.resolveSchoolIdNullable(supabase, ref);
      final data = await supabase
          .from('niveaux')
          .select('id, code, name, cycle, display_order')
          .order('display_order');

      final raw = (data as List).cast<Map<String, dynamic>>();
      final signal = await SchoolNiveauxScope.loadSignal(supabase, schoolId);
      final scoped = SchoolNiveauxScope.filterRawNiveaux(raw, signal);
      scoped.sort((a, b) {
        final sortA = getNiveauSortOrder(
          a['name']?.toString() ?? a['code']?.toString(),
        );
        final sortB = getNiveauSortOrder(
          b['name']?.toString() ?? b['code']?.toString(),
        );
        if (sortA != sortB) return sortA.compareTo(sortB);
        return (a['display_order'] as int? ?? 999)
            .compareTo(b['display_order'] as int? ?? 999);
      });
      return scoped;
    } catch (e) {
      debugPrint('Error fetching niveaux: $e');
      return [];
    }
  }

  Future<String?> create({
    required String title,
    required String content,
    String? targetClassId,
    String? targetStudentId,
    bool isPinned = false,
    bool isImportant = false,
    String scope = 'global',
    String announcementType = 'general',
    String senderType = 'administration',
    String? senderLabel,
    Map<String, dynamic>? payload,
    String? attachmentUrl,
    String? attachmentName,
    bool hasAttachment = false,
  }) async {
    final supabase = SupabaseConfig.client;
    final user = supabase.auth.currentUser;
    if (user == null) throw Exception('Non connecte');

    final resolvedSchoolId = await SchoolContext.resolveSchoolIdNullable(
      supabase,
      ref,
    );
    final profile = await supabase
        .from('users')
        .select('school_id, full_name')
        .eq('id', user.id)
        .maybeSingle();
    final schoolId = resolvedSchoolId ?? profile?['school_id'] as String?;
    if (schoolId == null || schoolId.isEmpty) {
      throw Exception('Établissement introuvable');
    }
    final adminName = profile?['full_name'] as String? ?? 'Admin';
    final hasValidAttachment =
        hasAttachment || (attachmentUrl != null && attachmentUrl.isNotEmpty);

    String? insertedId;

    if (scope == 'student' && targetStudentId != null) {
      // Get student's name safely within active school
      String studentName = 'Étudiant';
      try {
        final studentProfile = await supabase
            .from('users')
            .select('full_name')
            .eq('id', targetStudentId)
            .eq('school_id', schoolId)
            .maybeSingle();
        if (studentProfile != null && studentProfile['full_name'] != null) {
          studentName = studentProfile['full_name'] as String;
        }
      } catch (_) {}

      // Get student's class safely within active school
      String? studentClassId;
      try {
        final enrollment = await supabase
            .from('enrollments')
            .select('class_id')
            .eq('user_id', targetStudentId)
            .eq('school_id', schoolId)
            .order('created_at', ascending: false)
            .limit(1)
            .maybeSingle();
        studentClassId = enrollment?['class_id'] as String?;
      } catch (_) {}

      if (studentClassId == null) {
        try {
          final u = await supabase
              .from('users')
              .select('class_id')
              .eq('id', targetStudentId)
              .eq('school_id', schoolId)
              .maybeSingle();
          studentClassId = u?['class_id'] as String?;
        } catch (_) {}
      }

      if (studentClassId == null) {
        try {
          final anyClass = await supabase
              .from('classes')
              .select('id')
              .eq('school_id', schoolId)
              .limit(1)
              .maybeSingle();
          studentClassId = anyClass?['id'] as String?;
        } catch (_) {}
      }

      // Prepend student name to content with special marker for highlighting
      final highlightedContent = '**@$studentName** $content';

      final insertData = <String, dynamic>{
        'title': title,
        'body': highlightedContent,
        if (studentClassId != null) 'class_id': studentClassId,
        'school_id': schoolId,
        'is_pinned': isPinned,
        'is_important': isImportant,
        'created_by': user.id,
        'published_at': DateTime.now().toUtc().toIso8601String(),
        'announcement_type': announcementType,
        'sender_type': senderType,
        'sender_label': senderLabel ?? adminName,
        'sender_avatar_text': senderLabel != null && senderLabel.isNotEmpty
            ? senderLabel[0].toUpperCase()
            : adminName[0].toUpperCase(),
        if (hasValidAttachment) 'has_attachment': true,
        if (attachmentUrl != null && attachmentUrl.isNotEmpty)
          'attachment_url': attachmentUrl,
        if (attachmentName != null && attachmentName.isNotEmpty)
          'attachment_name': attachmentName,
        'payload': {
          ...?payload,
          'target_student_id': targetStudentId,
          'target_student_name': studentName,
          'scope': 'student',
        },
      };

      final result = await supabase
          .from('announcements_class')
          .insert(insertData)
          .select('id')
          .single();
      insertedId = result['id'];
    } else if (scope == 'class' && targetClassId != null) {
      final result = await supabase
          .from('announcements_class')
          .insert({
            'title': title,
            'body': content,
            'class_id': targetClassId,
            'school_id': schoolId,
            'is_pinned': isPinned,
            'is_important': isImportant,
            'created_by': user.id,
            'published_at': DateTime.now().toUtc().toIso8601String(),
            'announcement_type': announcementType,
            'sender_type': senderType,
            'sender_label': senderLabel,
            'sender_avatar_text': senderLabel != null && senderLabel.isNotEmpty
                ? senderLabel[0].toUpperCase()
                : null,
            if (hasValidAttachment) 'has_attachment': true,
            if (attachmentUrl != null && attachmentUrl.isNotEmpty)
              'attachment_url': attachmentUrl,
            if (attachmentName != null && attachmentName.isNotEmpty)
              'attachment_name': attachmentName,
            'payload': payload ?? {},
          })
          .select('id')
          .single();
      insertedId = result['id'];
    } else {
      if (schoolId.isEmpty) {
        throw Exception('Aucune école active sélectionnée.');
      }
      final result = await supabase
          .from('announcements_global')
          .insert({
            'title': title,
            'body': content,
            'school_id': schoolId,
            'is_pinned': isPinned,
            'is_important': isImportant,
            'created_by': user.id,
            'published_at': DateTime.now().toUtc().toIso8601String(),
            'announcement_type': announcementType,
            'sender_type': senderType,
            'sender_label': senderLabel,
            'sender_avatar_text': senderLabel != null && senderLabel.isNotEmpty
                ? senderLabel[0].toUpperCase()
                : null,
            if (hasValidAttachment) 'has_attachment': true,
            if (attachmentUrl != null && attachmentUrl.isNotEmpty)
              'attachment_url': attachmentUrl,
            if (attachmentName != null && attachmentName.isNotEmpty)
              'attachment_name': attachmentName,
            'payload': payload ?? {},
          })
          .select('id')
          .single();
      insertedId = result['id'];
    }
    ref.invalidateSelf();
    return insertedId;
  }

  /// Uploads attachment bytes to Supabase Storage and returns the public URL.
  Future<String> uploadAttachmentFile({
    String? announcementId,
    required String fileName,
    required Uint8List fileBytes,
    required String mimeType,
  }) async {
    final supabase = SupabaseConfig.client;
    final user = supabase.auth.currentUser;
    if (user == null) throw Exception('Non connecte');

    final resolvedSchoolId = await SchoolContext.resolveSchoolIdNullable(
      supabase,
      ref,
    );
    final profile = resolvedSchoolId == null
        ? await supabase
            .from('users')
            .select('school_id')
            .eq('id', user.id)
            .maybeSingle()
        : null;
    final schoolId =
        resolvedSchoolId ?? profile?['school_id'] as String? ?? 'unknown';

    const bucketName = SupabaseConfig.attachmentsBucket;

    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final folder = (announcementId != null && announcementId.isNotEmpty)
        ? announcementId
        : 'preupload';
    final storagePath =
        '$schoolId/announcements/$folder/${timestamp}_$safeName';

    try {
      await supabase.storage
          .from(bucketName)
          .uploadBinary(
            storagePath,
            fileBytes,
            fileOptions: FileOptions(
              contentType: mimeType,
              upsert: true,
            ),
          );
    } catch (e) {
      throw Exception(
        UserFriendlyError.format(
          e,
          fallback:
              'Unable to upload the attachment right now. Please try again.',
        ),
      );
    }

    return supabase.storage.from(bucketName).getPublicUrl(storagePath);
  }

  /// Inserts an attachment metadata row and optionally updates the parent
  /// announcement record.
  Future<void> attachUploadedFileMetadata({
    required String announcementId,
    required String scope,
    required String fileName,
    required String publicUrl,
    required String mimeType,
    required int fileSize,
    String? displayName,
    bool updateAnnouncementRecord = false,
  }) async {
    final supabase = SupabaseConfig.client;
    try {
      final insertData = <String, dynamic>{
        'announcement_id': announcementId,
        'scope': (scope == 'student') ? 'class' : scope,
        'file_name': fileName,
        'file_url': publicUrl,
        'file_type': mimeType,
        'file_size': fileSize,
      };

      if (displayName != null &&
          displayName.isNotEmpty &&
          displayName != fileName) {
        insertData['display_name'] = displayName;
      }

      await supabase.from('announcement_attachments').insert(insertData);
    } catch (e) {
      throw Exception(
        UserFriendlyError.format(
          e,
          fallback: 'Unable to save the attachment details. Please try again.',
        ),
      );
    }

    if (updateAnnouncementRecord) {
      try {
        final table = (scope == 'class' || scope == 'student')
            ? 'announcements_class'
            : 'announcements_global';
        await supabase
            .from(table)
            .update({
              'has_attachment': true,
              'attachment_url': publicUrl,
              'attachment_name': fileName,
            })
            .eq('id', announcementId);
      } catch (e) {
        throw Exception(
          UserFriendlyError.format(
            e,
            fallback:
                'Unable to update the announcement attachment status. Please try again.',
          ),
        );
      }
    }
  }

  Future<void> uploadAttachment({
    required String announcementId,
    required String scope,
    required String fileName,
    required Uint8List fileBytes,
    required String mimeType,
    String? displayName,
  }) async {
    final publicUrl = await uploadAttachmentFile(
      announcementId: announcementId,
      fileName: fileName,
      fileBytes: fileBytes,
      mimeType: mimeType,
    );

    await attachUploadedFileMetadata(
      announcementId: announcementId,
      scope: scope,
      fileName: fileName,
      publicUrl: publicUrl,
      mimeType: mimeType,
      fileSize: fileBytes.length,
      displayName: displayName,
      updateAnnouncementRecord: true,
    );
  }

  Future<void> deleteAttachment(String attachmentId) async {
    final supabase = SupabaseConfig.client;

    final att = await supabase
        .from('announcement_attachments')
        .select()
        .eq('id', attachmentId)
        .single();

    final fileUrl = att['file_url'] as String;
    final announcementId = att['announcement_id'] as String;
    final scope = att['scope'] as String;

    const bucketName = SupabaseConfig.attachmentsBucket;
    final urlParts = fileUrl.split('/$bucketName/');
    if (urlParts.length > 1) {
      final storagePath = urlParts[1];
      try {
        await supabase.storage.from(bucketName).remove([storagePath]);
      } catch (e) {
        debugPrint('Storage delete error: $e');
      }
    }

    await supabase
        .from('announcement_attachments')
        .delete()
        .eq('id', attachmentId);

    final remaining = await supabase
        .from('announcement_attachments')
        .select('id, file_url, file_name')
        .eq('announcement_id', announcementId);

    final table = (scope == 'class' || scope == 'student')
        ? 'announcements_class'
        : 'announcements_global';
    final remainingList = remaining as List;
    if (remainingList.isEmpty) {
      await supabase
          .from(table)
          .update({
            'has_attachment': false,
            'attachment_url': null,
            'attachment_name': null,
          })
          .eq('id', announcementId);
    } else {
      final first = remainingList.first;
      await supabase
          .from(table)
          .update({
            'has_attachment': true,
            'attachment_url': first['file_url'],
            'attachment_name': first['file_name'],
          })
          .eq('id', announcementId);
    }
  }

  Future<void> updateAnnouncement({
    required String id,
    required String title,
    required String content,
    String? targetClassId,
    bool isPinned = false,
    bool isImportant = false,
    String scope = 'global',
    String announcementType = 'general',
    String senderType = 'administration',
    String? senderLabel,
    Map<String, dynamic>? payload,
  }) async {
    final supabase = SupabaseConfig.client;

    final updateData = <String, dynamic>{
      'title': title,
      'body': content,
      'is_pinned': isPinned,
      'is_important': isImportant,
      'announcement_type': announcementType,
      'sender_type': senderType,
      'sender_label': senderLabel,
      'sender_avatar_text': senderLabel != null && senderLabel.isNotEmpty
          ? senderLabel[0].toUpperCase()
          : null,
      'payload': payload ?? {},
    };

    if (targetClassId != null && targetClassId.isNotEmpty && scope != 'global') {
      updateData['class_id'] = targetClassId;
    }

    final targetTable = (scope == 'class' || scope == 'student')
        ? 'announcements_class'
        : 'announcements_global';
    final fallbackTable = (targetTable == 'announcements_class')
        ? 'announcements_global'
        : 'announcements_class';

    try {
      final res = await supabase
          .from(targetTable)
          .update(updateData)
          .eq('id', id)
          .select('id');
      if ((res as List).isEmpty) {
        await supabase
            .from(fallbackTable)
            .update(updateData)
            .eq('id', id);
      }
    } catch (_) {
      try {
        await supabase
            .from(fallbackTable)
            .update(updateData)
            .eq('id', id);
      } catch (e) {
        debugPrint('Error updating announcement: $e');
        rethrow;
      }
    }
    ref.invalidateSelf();
  }

  Future<void> _deleteAnnouncementIds(
    String primaryTable,
    String fallbackTable,
    List<String> ids,
  ) async {
    if (ids.isEmpty) return;
    final supabase = SupabaseConfig.client;

    // Best-effort attachment cleanup first.
    try {
      await supabase
          .from('announcement_attachments')
          .delete()
          .inFilter('announcement_id', ids);
    } catch (_) {}

    Future<List<String>> tryHardDelete(String table, List<String> targetIds) async {
      final rows = await supabase
          .from(table)
          .delete()
          .inFilter('id', targetIds)
          .select('id');
      return (rows as List)
          .map((e) => e['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
    }

    Future<List<String>> trySoftDelete(String table, List<String> targetIds) async {
      final now = DateTime.now().toUtc().toIso8601String();
      final rows = await supabase
          .from(table)
          .update({'deleted_at': now})
          .inFilter('id', targetIds)
          .select('id');
      return (rows as List)
          .map((e) => e['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
    }

    final removed = <String>{};
    Object? lastError;

    for (final table in [primaryTable, fallbackTable]) {
      final remaining = ids.where((id) => !removed.contains(id)).toList();
      if (remaining.isEmpty) break;
      try {
        removed.addAll(await tryHardDelete(table, remaining));
      } catch (e) {
        lastError = e;
        try {
          removed.addAll(await trySoftDelete(table, remaining));
        } catch (e2) {
          lastError = e2;
        }
      }
    }

    if (removed.length < ids.length) {
      if (lastError != null) {
        throw lastError;
      }
      throw Exception(
        'Impossible de supprimer cette annonce (droits insuffisants ou annonce introuvable).',
      );
    }
  }

  Future<void> delete(String id, {String scope = 'global'}) async {
    final previous = state.value;
    state.whenData((s) {
      state = AsyncData(s.copyWith(
        announcements: s.announcements.where((a) => a.id != id).toList(),
      ));
    });

    final primaryTable = (scope == 'class' || scope == 'student')
        ? 'announcements_class'
        : 'announcements_global';
    final fallbackTable = primaryTable == 'announcements_class'
        ? 'announcements_global'
        : 'announcements_class';

    try {
      await _deleteAnnouncementIds(primaryTable, fallbackTable, [id]);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> bulkDelete(List<AnnouncementModel> announcements) async {
    final previous = state.value;
    final ids = announcements.map((a) => a.id).toSet();
    state.whenData((s) {
      state = AsyncData(s.copyWith(
        announcements: s.announcements.where((a) => !ids.contains(a.id)).toList(),
      ));
    });

    final globalIds = announcements
        .where((a) => a.scope == 'global')
        .map((a) => a.id)
        .toList();
    final classOrStudentIds = announcements
        .where((a) => a.scope == 'class' || a.scope == 'student')
        .map((a) => a.id)
        .toList();

    try {
      await Future.wait([
        if (globalIds.isNotEmpty)
          _deleteAnnouncementIds(
            'announcements_global',
            'announcements_class',
            globalIds,
          ),
        if (classOrStudentIds.isNotEmpty)
          _deleteAnnouncementIds(
            'announcements_class',
            'announcements_global',
            classOrStudentIds,
          ),
      ]);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> bulkTogglePin(
    List<AnnouncementModel> announcements,
    bool pinned,
  ) async {
    final previous = state.value;
    final ids = announcements.map((a) => a.id).toSet();
    state.whenData((s) {
      final updated = s.announcements.map((a) {
        if (ids.contains(a.id)) {
          return a.copyWith(isPinned: pinned);
        }
        return a;
      }).toList();
      state = AsyncData(s.copyWith(announcements: updated));
    });

    final supabase = SupabaseConfig.client;
    final globalIds = announcements
        .where((a) => a.scope == 'global')
        .map((a) => a.id)
        .toList();
    final classOrStudentIds = announcements
        .where((a) => a.scope == 'class' || a.scope == 'student')
        .map((a) => a.id)
        .toList();

    try {
      if (globalIds.isNotEmpty) {
        await supabase
            .from('announcements_global')
            .update({'is_pinned': pinned})
            .inFilter('id', globalIds);
      }
      if (classOrStudentIds.isNotEmpty) {
        await supabase
            .from('announcements_class')
            .update({'is_pinned': pinned})
            .inFilter('id', classOrStudentIds);
      }
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> bulkToggleImportant(
    List<AnnouncementModel> announcements,
    bool important,
  ) async {
    final previous = state.value;
    final ids = announcements.map((a) => a.id).toSet();
    state.whenData((s) {
      final updated = s.announcements.map((a) {
        if (ids.contains(a.id)) {
          return a.copyWith(isImportant: important);
        }
        return a;
      }).toList();
      state = AsyncData(s.copyWith(announcements: updated));
    });

    final supabase = SupabaseConfig.client;
    final globalIds = announcements
        .where((a) => a.scope == 'global')
        .map((a) => a.id)
        .toList();
    final classOrStudentIds = announcements
        .where((a) => a.scope == 'class' || a.scope == 'student')
        .map((a) => a.id)
        .toList();

    try {
      if (globalIds.isNotEmpty) {
        await supabase
            .from('announcements_global')
            .update({'is_important': important})
            .inFilter('id', globalIds);
      }
      if (classOrStudentIds.isNotEmpty) {
        await supabase
            .from('announcements_class')
            .update({'is_important': important})
            .inFilter('id', classOrStudentIds);
      }
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> togglePin(
    String id,
    bool pinned, {
    String scope = 'global',
  }) async {
    final previous = state.value;
    state.whenData((s) {
      final updated = s.announcements.map((a) {
        if (a.id == id) {
          return a.copyWith(isPinned: !pinned);
        }
        return a;
      }).toList();
      state = AsyncData(s.copyWith(announcements: updated));
    });

    final supabase = SupabaseConfig.client;

    try {
      if (scope == 'class' || scope == 'student') {
        await supabase
            .from('announcements_class')
            .update({'is_pinned': !pinned})
            .eq('id', id);
      } else {
        await supabase
            .from('announcements_global')
            .update({'is_pinned': !pinned})
            .eq('id', id);
      }
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }
}

final announcementsProvider =
    AsyncNotifierProvider<AnnouncementsNotifier, AnnouncementsState>(
      AnnouncementsNotifier.new,
    );
