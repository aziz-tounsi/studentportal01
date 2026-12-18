import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../data/services/offline_cache_service.dart';
import '../../data/services/student_seen_service.dart';
import '../../core/services/connectivity_service.dart';
import 'auth_provider.dart';

/// Model for suggestion attachment
class SuggestionAttachment {
  final String id;
  final String fileUrl;
  final String fileName;
  final String? fileType;
  final int? fileSize;

  SuggestionAttachment({
    required this.id,
    required this.fileUrl,
    required this.fileName,
    this.fileType,
    this.fileSize,
  });

  factory SuggestionAttachment.fromJson(Map<String, dynamic> json) {
    return SuggestionAttachment(
      id: json['id']?.toString() ?? '',
      fileUrl: json['file_url']?.toString() ?? '',
      fileName: json['file_name']?.toString() ?? '',
      fileType: json['file_type']?.toString(),
      fileSize: json['file_size'] as int?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'file_url': fileUrl,
      'file_name': fileName,
      'file_type': fileType,
      'file_size': fileSize,
    };
  }
}

/// Model for admin reply
class SuggestionReply {
  final String id;
  final String replyText;
  final DateTime createdAt;

  SuggestionReply({
    required this.id,
    required this.replyText,
    required this.createdAt,
  });

  factory SuggestionReply.fromJson(Map<String, dynamic> json) {
    return SuggestionReply(
      id: json['id']?.toString() ?? '',
      replyText: json['reply_text']?.toString() ?? json['body']?.toString() ?? json['message']?.toString() ?? '',
      createdAt: json['created_at'] != null ? DateTime.parse(json['created_at'].toString()) : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'reply_text': replyText,
      'created_at': createdAt.toIso8601String(),
    };
  }
}

/// Model for student suggestion
class Suggestion {
  final String id;
  final String? studentId;
  final String title;
  final String body;
  final String suggestionType;
  final String status;
  final bool isRead;
  final bool hasAttachment;
  final DateTime createdAt;
  final DateTime? readAt;
  final List<SuggestionAttachment> attachments;
  final List<SuggestionReply> replies;

  Suggestion({
    required this.id,
    this.studentId,
    required this.title,
    required this.body,
    this.suggestionType = 'general',
    this.status = 'pending',
    this.isRead = false,
    this.hasAttachment = false,
    required this.createdAt,
    this.readAt,
    this.attachments = const [],
    this.replies = const [],
  });

  factory Suggestion.fromJson(
    Map<String, dynamic> json, {
    List<SuggestionAttachment> attachments = const [],
    List<SuggestionReply> replies = const [],
  }) {
    return Suggestion(
      id: json['id']?.toString() ?? '',
      studentId: json['student_id']?.toString(),
      title: json['title']?.toString() ?? json['subject']?.toString() ?? '',
      body: json['body']?.toString() ?? json['content']?.toString() ?? json['message']?.toString() ?? '',
      suggestionType: json['suggestion_type']?.toString() ?? 'general',
      status: json['status']?.toString() ?? 'pending',
      isRead: json['is_read'] as bool? ?? false,
      hasAttachment: json['has_attachment'] as bool? ?? false,
      createdAt: json['created_at'] != null ? DateTime.parse(json['created_at'].toString()) : DateTime.now(),
      readAt: json['read_at'] != null ? DateTime.tryParse(json['read_at'].toString()) : null,
      attachments: attachments,
      replies: replies,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'student_id': studentId,
      'title': title,
      'body': body,
      'suggestion_type': suggestionType,
      'status': status,
      'is_read': isRead,
      'has_attachment': hasAttachment,
      'created_at': createdAt.toIso8601String(),
      'read_at': readAt?.toIso8601String(),
      'attachments': attachments.map((a) => a.toJson()).toList(),
      'replies': replies.map((r) => r.toJson()).toList(),
    };
  }

  factory Suggestion.fromCachedJson(Map<String, dynamic> json) {
    final atts = (json['attachments'] as List?)
        ?.map((a) => SuggestionAttachment.fromJson(Map<String, dynamic>.from(a as Map)))
        .toList() ?? [];
    final reps = (json['replies'] as List?)
        ?.map((r) => SuggestionReply.fromJson(Map<String, dynamic>.from(r as Map)))
        .toList() ?? [];
    return Suggestion.fromJson(json, attachments: atts, replies: reps);
  }
}

/// Lightweight attachment descriptor for optimistic suggestion submission
class PendingSuggestionUpload {
  final String name;
  final String? previewUrl;
  final String? extension;
  final int? size;
  final Uint8List? bytes;
  final Future<Uint8List?> Function()? loadBytes;

  const PendingSuggestionUpload({
    required this.name,
    this.previewUrl,
    this.extension,
    this.size,
    this.bytes,
    this.loadBytes,
  });
}

/// Holds locally submitted suggestions immediately before DB persistence finishes
class OptimisticSuggestionsNotifier extends StateNotifier<List<Suggestion>> {
  final String userId;

  OptimisticSuggestionsNotifier(this.userId) : super(const []);

  void add(Suggestion suggestion) {
    state = [suggestion, ...state.where((s) => s.id != suggestion.id)];
  }

  void replace(String tempId, Suggestion confirmed) {
    final exists = state.any((s) => s.id == tempId);
    if (!exists) {
      state = [confirmed, ...state.where((s) => s.id != confirmed.id)];
      return;
    }
    state = [
      for (final s in state)
        if (s.id == tempId) confirmed else s,
    ];
  }

  void remove(String id) {
    if (!state.any((s) => s.id == id)) return;
    state = state.where((s) => s.id != id).toList();
  }
}

final optimisticSuggestionsProvider =
    StateNotifierProvider<OptimisticSuggestionsNotifier, List<Suggestion>>(
  (ref) {
    final userId = ref.watch(authProvider.select((s) => s.user?.id ?? ''));
    return OptimisticSuggestionsNotifier(userId);
  },
);

/// Captures any background error after an optimistic suggestion submission
final suggestionSubmissionErrorProvider = StateProvider<String?>((ref) => null);

/// Loading state for suggestions refresh
final suggestionsRefreshingProvider = StateProvider<bool>((ref) => false);

/// Provider for user's suggestions with resilient offline cache
final suggestionsProvider = FutureProvider<List<Suggestion>>((ref) async {
  final supabase = Supabase.instance.client;
  final authSlice = ref.watch(
    authProvider.select(
      (s) => (
        isLoading: s.isLoading,
        userId: s.user?.id,
        schoolId: s.user?.schoolId,
      ),
    ),
  );

  final userId = authSlice.userId ?? supabase.auth.currentUser?.id;
  final schoolId = authSlice.schoolId;

  if (authSlice.isLoading || userId == null || userId.isEmpty) {
    return [];
  }

  final cacheKey = 'suggestions_${schoolId ?? 's'}_$userId';
  List<Suggestion>? readCachedSuggestions() {
    final cached = OfflineCacheService.instance.getList(cacheKey);
    if (cached != null && cached.isNotEmpty) {
      return cached
          .map(
            (item) =>
                Suggestion.fromCachedJson(Map<String, dynamic>.from(item as Map)),
          )
          .where((s) => s.studentId == userId)
          .toList();
    }
    return null;
  }

  if (ConnectivityService.instance.isOffline) {
    final cached = readCachedSuggestions();
    if (cached != null) return cached;
  }

  try {
    // Fetch suggestions
    final response = await supabase
        .from('suggestions')
        .select()
        .eq('student_id', userId)
        .order('created_at', ascending: false)
        .timeout(const Duration(seconds: 6));

    final suggestions = response as List;
    final suggestionIds = suggestions
        .map((s) => s['id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toList();
    final suggestionIdSet = suggestionIds.toSet();
    final knownReplyIds = <String>{};

    final Map<String, List<SuggestionAttachment>> attachmentsMap = {};
    final Map<String, List<SuggestionReply>> repliesMap = {};

    if (suggestionIds.isNotEmpty) {
      // Fetch attachments
      final attachmentsResponse = await supabase
          .from('suggestion_attachments')
          .select()
          .inFilter('suggestion_id', suggestionIds);

      for (final att in (attachmentsResponse as List)) {
        final suggestionId = att['suggestion_id']?.toString() ?? '';
        if (suggestionId.isEmpty) continue;
        final attachment = SuggestionAttachment.fromJson(att);
        attachmentsMap.putIfAbsent(suggestionId, () => []).add(attachment);
      }

      // Fetch replies
      final repliesResponse = await supabase
          .from('suggestion_replies')
          .select()
          .inFilter('suggestion_id', suggestionIds)
          .order('created_at', ascending: true);

      for (final reply in (repliesResponse as List)) {
        final suggestionId = reply['suggestion_id']?.toString() ?? '';
        if (suggestionId.isEmpty) continue;
        final replyObj = SuggestionReply.fromJson(reply);
        if (replyObj.id.isNotEmpty) {
          knownReplyIds.add(replyObj.id);
        }
        repliesMap.putIfAbsent(suggestionId, () => []).add(replyObj);
      }
    }

    final results = suggestions
        .where((json) {
          final type = json['suggestion_type']?.toString().toLowerCase() ?? '';
          final title = (json['title'] ?? json['subject'] ?? '').toString();
          final body =
              (json['body'] ?? json['content'] ?? json['message'] ?? '').toString();
          if (type == 'bug_report' || type == 'bug') return false;
          if (title.contains('[BUG REPORT') || body.contains('[BUG REPORT')) {
            return false;
          }
          return true;
        })
        .map(
          (json) => Suggestion.fromJson(
            json,
            attachments: attachmentsMap[json['id']] ?? [],
            replies: repliesMap[json['id']] ?? [],
          ),
        )
        .toList();

    // Persist strictly to scoped offline cache
    await OfflineCacheService.instance.setJson(
      cacheKey,
      results.map((s) => s.toJson()).toList(),
      userId: userId,
      schoolId: schoolId,
    );

    // Realtime subscription scoped strictly to this student's suggestions & replies
    RealtimeChannel? channel;
    try {
      channel = supabase
          .channel('suggestions_realtime_$userId')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'suggestions',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'student_id',
              value: userId,
            ),
            callback: (_) {
              debugPrint('Realtime: suggestions table changed -> refreshing');
              ref.invalidateSelf();
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'suggestion_replies',
            callback: (payload) {
              final newSugId = payload.newRecord['suggestion_id']?.toString();
              final oldSugId = payload.oldRecord['suggestion_id']?.toString();
              final oldReplyId = payload.oldRecord['id']?.toString();
              final isRelevant =
                  (newSugId != null && suggestionIdSet.contains(newSugId)) ||
                  (oldSugId != null && suggestionIdSet.contains(oldSugId)) ||
                  (oldReplyId != null && knownReplyIds.contains(oldReplyId));
              if (!isRelevant) return;
              debugPrint('Realtime: suggestion_replies changed -> refreshing');
              ref.invalidateSelf();
            },
          )
          .subscribe();
      ref.onDispose(() {
        if (channel != null) {
          try {
            supabase.removeChannel(channel);
          } catch (_) {}
        }
      });
    } catch (_) {}

    ConnectivityService.instance.reportNetworkSuccess();
    return results;
  } catch (e) {
    debugPrint('suggestionsProvider error (offline?): $e');
    ConnectivityService.instance.reportNetworkError(e);

    final cached = OfflineCacheService.instance.getList(cacheKey);
    if (cached != null && cached.isNotEmpty) {
      return cached
          .map(
            (item) =>
                Suggestion.fromCachedJson(Map<String, dynamic>.from(item as Map)),
          )
          .where((s) => s.studentId == userId)
          .toList();
    }
    return [];
  }
});

/// Provider for creating a suggestion
final suggestionRepositoryProvider = Provider((ref) => SuggestionRepository(ref));

class SuggestionRepository {
  final Ref ref;
  
  SuggestionRepository(this.ref);

  /// Immediately appends an optimistic suggestion to the UI and finishes
  /// attachment uploads, DB persistence, and Admin Realtime broadcast in the background.
  void submitSuggestionOptimistically({
    required String title,
    required String body,
    String suggestionType = 'general',
    List<PendingSuggestionUpload> files = const [],
  }) {
    final supabase = Supabase.instance.client;
    final authState = ref.read(authProvider);
    final session = supabase.auth.currentSession;

    if (!authState.isAuthenticated && session == null) {
      throw Exception('User not authenticated');
    }

    final userId = authState.user?.id ?? session?.user.id;
    if (userId == null || userId.isEmpty) {
      throw Exception('User ID not available');
    }

    final tempId = 'local_${DateTime.now().microsecondsSinceEpoch}';
    final now = DateTime.now();
    final optimisticAttachments = [
      for (int i = 0; i < files.length; i++)
        SuggestionAttachment(
          id: '${tempId}_att_$i',
          fileUrl: files[i].previewUrl ?? '',
          fileName: files[i].name,
          fileType: files[i].extension,
          fileSize: files[i].size,
        ),
    ];

    final optimisticSuggestion = Suggestion(
      id: tempId,
      studentId: userId,
      title: title,
      body: body,
      suggestionType: suggestionType,
      status: 'sent',
      isRead: false,
      hasAttachment: files.isNotEmpty,
      createdAt: now,
      attachments: optimisticAttachments,
      replies: const [],
    );

    ref.read(suggestionSubmissionErrorProvider.notifier).state = null;
    ref.read(optimisticSuggestionsProvider.notifier).add(optimisticSuggestion);

    unawaited(
      _completeOptimisticSubmission(
        tempId: tempId,
        expectedUserId: userId,
        title: title,
        body: body,
        suggestionType: suggestionType,
        files: files,
      ),
    );
  }

  Future<void> _completeOptimisticSubmission({
    required String tempId,
    required String expectedUserId,
    required String title,
    required String body,
    required String suggestionType,
    required List<PendingSuggestionUpload> files,
  }) async {
    try {
      final supabase = Supabase.instance.client;
      List<String>? attachmentUrls;
      List<String>? attachmentNames;
      List<String>? attachmentTypes;
      List<int>? attachmentSizes;

      if (files.isNotEmpty) {
        final uploaded = await Future.wait(
          files.asMap().entries.map((entry) async {
            final idx = entry.key;
            final file = entry.value;
            try {
              final bytes =
                  file.bytes ??
                  (file.loadBytes != null ? await file.loadBytes!() : null);
              if (bytes == null) return null;
              final timestamp = DateTime.now().millisecondsSinceEpoch;
              final storePath = '$expectedUserId/${timestamp}_${idx}_${file.name}';
              await supabase.storage
                  .from('suggestions')
                  .uploadBinary(storePath, bytes);
              final url = supabase.storage
                  .from('suggestions')
                  .getPublicUrl(storePath);
              return (
                url: url,
                name: file.name,
                type: file.extension ?? '',
                size: file.size ?? bytes.length,
              );
            } catch (e) {
              debugPrint('Error uploading optimistic file: $e');
              return null;
            }
          }),
        );

        final successful = uploaded.whereType<({String url, String name, String type, int size})>().toList();
        if (successful.isNotEmpty) {
          attachmentUrls = successful.map((u) => u.url).toList();
          attachmentNames = successful.map((u) => u.name).toList();
          attachmentTypes = successful.map((u) => u.type).toList();
          attachmentSizes = successful.map((u) => u.size).toList();
        }
      }

      final created = await _insertSuggestionRecord(
        title: title,
        body: body,
        suggestionType: suggestionType,
        attachmentUrls: attachmentUrls,
        attachmentNames: attachmentNames,
        attachmentTypes: attachmentTypes,
        attachmentSizes: attachmentSizes,
      );

      final confirmed = Suggestion.fromJson(
        created.row,
        attachments: created.attachments,
        replies: const [],
      );

      if (ref.read(authProvider).user?.id == expectedUserId ||
          Supabase.instance.client.auth.currentUser?.id == expectedUserId) {
        ref
            .read(optimisticSuggestionsProvider.notifier)
            .replace(tempId, confirmed);
        try {
          // ignore: unused_result
          await ref.refresh(suggestionsProvider.future);
          ref
              .read(optimisticSuggestionsProvider.notifier)
              .remove(confirmed.id);
        } catch (e) {
          debugPrint('Background suggestions reconciliation skipped: $e');
        }
      }
    } catch (e) {
      debugPrint('Background suggestion submission failed: $e');
      ref.read(optimisticSuggestionsProvider.notifier).remove(tempId);
      ref.read(suggestionSubmissionErrorProvider.notifier).state = '$e';
    }
  }

  Future<String> createSuggestion({
    required String title,
    required String body,
    String suggestionType = 'general',
    List<String>? attachmentUrls,
    List<String>? attachmentNames,
    List<String>? attachmentTypes,
    List<int>? attachmentSizes,
  }) async {
    final created = await _insertSuggestionRecord(
      title: title,
      body: body,
      suggestionType: suggestionType,
      attachmentUrls: attachmentUrls,
      attachmentNames: attachmentNames,
      attachmentTypes: attachmentTypes,
      attachmentSizes: attachmentSizes,
    );
    return created.row['id'] as String;
  }

  Future<({Map<String, dynamic> row, List<SuggestionAttachment> attachments})>
  _insertSuggestionRecord({
    required String title,
    required String body,
    String suggestionType = 'general',
    List<String>? attachmentUrls,
    List<String>? attachmentNames,
    List<String>? attachmentTypes,
    List<int>? attachmentSizes,
  }) async {
    final supabase = Supabase.instance.client;
    final authState = ref.read(authProvider);
    final session = supabase.auth.currentSession;

    // Check both authState and session directly
    if (!authState.isAuthenticated && session == null) {
      throw Exception('User not authenticated');
    }

    // Get userId from authState or directly from session
    final userId = authState.user?.id ?? session?.user.id;
    if (userId == null) {
      throw Exception('User ID not available');
    }

    final enrollment = authState.enrollment;

    // Create suggestion
    final suggestionData = {
      'student_id': userId,
      'subject': title, // Old field name for backward compatibility
      'title': title,   // New field name
      'message': body,  // Old field name for backward compatibility
      'body': body,     // New field name
      'suggestion_type': suggestionType,
      'status': 'sent',  // Database enum: sent, read, replied
      'has_attachment': attachmentUrls != null && attachmentUrls.isNotEmpty,
      'student_name': authState.user?.fullName,
      'student_code': authState.user?.studentCode,
      'class_id': enrollment?.classId,
      'class_name': enrollment?.classInfo?.name,
      'group_id': enrollment?.groupId,
      'enrollment_id': enrollment?.id,
      'school_id': authState.user?.schoolId,
    };

    final response = await supabase
        .from('suggestions')
        .insert(suggestionData)
        .select()
        .single();

    final suggestionId = response['id'] as String;
    final insertedAttachments = <SuggestionAttachment>[];

    // Add attachments if any
    if (attachmentUrls != null && attachmentUrls.isNotEmpty) {
      for (int i = 0; i < attachmentUrls.length; i++) {
        final attRow = await supabase
            .from('suggestion_attachments')
            .insert({
              'suggestion_id': suggestionId,
              'file_url': attachmentUrls[i],
              'file_name': attachmentNames?[i] ?? 'attachment_$i',
              'file_type': attachmentTypes?[i],
              'file_size': attachmentSizes?[i],
            })
            .select()
            .single();
        insertedAttachments.add(SuggestionAttachment.fromJson(attRow));
      }
    }

    // Best-effort instant Realtime Broadcast for sub-100ms Admin Dashboard delivery
    final schoolId = authState.user?.schoolId;
    if (schoolId != null && schoolId.isNotEmpty) {
      try {
        final channel = supabase.channel('school_suggestions_$schoolId');
        channel.subscribe((status, [_]) async {
          if (status == RealtimeSubscribeStatus.subscribed) {
            try {
              await channel.sendBroadcastMessage(
                event: 'suggestion_created',
                payload: response,
              );
            } catch (_) {}
            Future.delayed(const Duration(milliseconds: 500), () {
              try {
                supabase.removeChannel(channel);
              } catch (_) {}
            });
          }
        });
      } catch (_) {}
    }

    return (row: response, attachments: insertedAttachments);
  }

  Future<String> uploadFile(String filePath, String fileName) async {
    final supabase = Supabase.instance.client;
    final userId = supabase.auth.currentUser!.id;
    
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final storePath = '$userId/${timestamp}_$fileName';
    
    await supabase.storage
        .from('suggestions')
        .uploadBinary(storePath, Uint8List.fromList(await _readFileBytes(filePath)));
    
    return supabase.storage.from('suggestions').getPublicUrl(storePath);
  }

  Future<List<int>> _readFileBytes(String filePath) async {
    // This would use dart:io File.readAsBytes() in a real implementation
    // For web, you'd handle it differently with html.File
    throw UnimplementedError('File reading not implemented for this platform');
  }
}

// Count providers for suggestions
final pendingSuggestionsCountProvider = Provider<int>((ref) {
  final suggestions = ref.watch(suggestionsProvider);
  return suggestions.when(
    data: (list) => list.where((s) => s.status == 'pending' && !s.isRead).length,
    loading: () => 0,
    error: (_, _) => 0,
  );
});

final readSuggestionsCountProvider = Provider<int>((ref) {
  final suggestions = ref.watch(suggestionsProvider);
  return suggestions.when(
    data: (list) => list.where((s) => s.isRead).length,
    loading: () => 0,
    error: (_, _) => 0,
  );
});

/// Set of suggestion IDs whose replies have been seen/read by the student
final readRepliedSuggestionsProvider =
    StateNotifierProvider<ReadRepliedSuggestionsNotifier, Set<String>>((ref) {
  final userId = ref.watch(authProvider.select((s) => s.user?.id ?? ''));
  return ReadRepliedSuggestionsNotifier(userId);
});

class ReadRepliedSuggestionsNotifier extends StateNotifier<Set<String>> {
  final String userId;
  static const _storagePrefix = 'read_replied_suggestions_';

  ReadRepliedSuggestionsNotifier(this.userId) : super({}) {
    if (userId.isNotEmpty) {
      _loadFromCache();
      _syncRemote();
    }
  }

  void _loadFromCache() {
    if (userId.isEmpty) return;
    try {
      final cachedList = OfflineCacheService.instance.getList('$_storagePrefix$userId');
      if (cachedList != null) {
        state = cachedList.map((e) => e.toString()).toSet();
      }
    } catch (e) {
      debugPrint('ReadRepliedSuggestionsNotifier load error: $e');
    }
  }

  Future<void> _syncRemote() async {
    if (userId.isEmpty) return;
    try {
      final remoteIds = await StudentSeenService.fetchSeenIds(
        userId,
        [StudentSeenService.typeSuggestionReply],
      );
      if (remoteIds.isNotEmpty) {
        final merged = Set<String>.from(state)..addAll(remoteIds);
        if (merged.length != state.length) {
          state = merged;
          await OfflineCacheService.instance.setJson('$_storagePrefix$userId', merged.toList());
        }
      }
      unawaited(StudentSeenService.syncPendingQueue());
    } catch (e) {
      debugPrint('ReadRepliedSuggestionsNotifier _syncRemote error: $e');
    }
  }

  Future<void> syncRemote() => _syncRemote();

  Future<void> markAsRead(String id) async {
    if (state.contains(id)) return;
    final updated = Set<String>.from(state)..add(id);
    state = updated;
    await OfflineCacheService.instance.setJson('$_storagePrefix$userId', updated.toList());
    if (userId.isNotEmpty && userId != 'default_user') {
      unawaited(StudentSeenService.markItemSeen(userId, StudentSeenService.typeSuggestionReply, id));
    }
  }

  bool isRead(String id) => state.contains(id);
}

final repliedSuggestionsCountProvider = Provider<int>((ref) {
  final suggestions = ref.watch(suggestionsProvider);
  final readRepliedIds = ref.watch(readRepliedSuggestionsProvider);
  return suggestions.when(
    data: (list) => list.where((s) => s.replies.isNotEmpty && !readRepliedIds.contains(s.id)).length,
    loading: () => 0,
    error: (_, _) => 0,
  );
});

/// Count of suggestions that have been replied to OR marked as seen by admin
final repliedOrSeenSuggestionsCountProvider = Provider<int>((ref) {
  final suggestions = ref.watch(suggestionsProvider);
  final readRepliedIds = ref.watch(readRepliedSuggestionsProvider);
  return suggestions.when(
    data: (list) => list.where((s) => (s.replies.isNotEmpty || s.isRead) && !readRepliedIds.contains(s.id)).length,
    loading: () => 0,
    error: (_, _) => 0,
  );
});

final allSuggestionsCountProvider = Provider<int>((ref) {
  final suggestions = ref.watch(suggestionsProvider);
  return suggestions.when(
    data: (list) => list.length,
    loading: () => 0,
    error: (_, _) => 0,
  );
});

