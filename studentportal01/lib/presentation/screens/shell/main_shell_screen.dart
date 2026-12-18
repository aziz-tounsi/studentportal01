import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;
import '../../providers/announcements_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/school_provider.dart';
import '../../providers/student_context_provider.dart';
import '../../providers/suggestions_provider.dart';
import '../../widgets/bubble_nav_bar.dart';
import '../../../core/services/notification_service.dart';
import '../../../data/models/document_model.dart';
import '../../../data/services/offline_cache_service.dart';
import '../../../data/services/student_seen_service.dart';
import '../documents/documents_screen.dart';
import '../emploi/emploi_screen.dart' as emploi show timetableProvider, isExamPeriodProvider;
import '../resultats/resultats_screen.dart' show gradesProvider;

/// Wraps authenticated app shell to manage FCM token sync and Supabase Realtime
/// provider refreshes plus deduplicated native OS notifications.
class RealtimeNotificationWrapper extends ConsumerStatefulWidget {
  final Widget child;

  const RealtimeNotificationWrapper({
    super.key,
    required this.child,
  });

  @override
  ConsumerState<RealtimeNotificationWrapper> createState() =>
      _RealtimeNotificationWrapperState();
}

class _RealtimeNotificationWrapperState
    extends ConsumerState<RealtimeNotificationWrapper>
    with WidgetsBindingObserver {
  DateTime? _lastResumeSync;
  DateTime? _lastPausedAt;
  RealtimeChannel? _globalRealtimeChannel;
  String? _subscribedUserId;
  Timer? _periodicCatchUpTimer;
  final Set<String> _alertedNotificationIds = {};

  void _loadAlertedIds(String userId) {
    try {
      final cached = OfflineCacheService.instance.getList('alerted_notification_ids_$userId');
      if (cached != null) {
        _alertedNotificationIds.addAll(cached.map((e) => e.toString()));
      }
    } catch (_) {}
  }

  void _markAsAlerted(String userId, String id) {
    _alertedNotificationIds.add(id);
    if (_alertedNotificationIds.length > 200) {
      _alertedNotificationIds.removeAll(_alertedNotificationIds.take(50).toList());
    }
    unawaited(OfflineCacheService.instance.setJson(
      'alerted_notification_ids_$userId',
      _alertedNotificationIds.toList(),
    ));
  }

  void _syncExistingNotificationIdsAsAlerted() {
    if (!mounted) return;
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null) return;
    final userId = session.user.id;
    if (_alertedNotificationIds.isEmpty) {
      _loadAlertedIds(userId);
    }
    try {
      final globalList = ref.read(globalAnnouncementsProvider).valueOrNull ?? [];
      final classList = ref.read(classMessagesProvider).valueOrNull ?? [];
      for (final a in globalList) {
        _alertedNotificationIds.add(a.id);
      }
      for (final m in classList) {
        _alertedNotificationIds.add(m.id);
      }
      unawaited(OfflineCacheService.instance.setJson(
        'alerted_notification_ids_$userId',
        _alertedNotificationIds.toList(),
      ));
    } catch (e) {
      debugPrint('Sync existing notification IDs error: $e');
    }
  }

  String? _extractAnnouncementImageUrl(Map<String, dynamic> record) {
    final payload = record['payload'];
    if (payload is Map) {
      final pUrl =
          (payload['image_url'] ?? payload['imageUrl'])?.toString().trim();
      if (LocalNotificationService.isImageUrl(pUrl)) return pUrl;
      final atts = payload['attachments'];
      if (atts is List) {
        for (final item in atts) {
          if (item is Map) {
            final u = (item['file_url'] ?? item['fileUrl'] ?? item['url'])
                ?.toString()
                .trim();
            final m = (item['mime_type'] ??
                    item['file_type'] ??
                    item['mimeType'])
                ?.toString();
            final n = (item['file_name'] ?? item['fileName'])?.toString();
            if (LocalNotificationService.isImageUrl(
              u,
              fileName: n,
              mimeType: m,
            )) {
              return u;
            }
          }
        }
      }
    }
    final attUrl = record['attachment_url']?.toString().trim();
    final attName = record['attachment_name']?.toString();
    if (LocalNotificationService.isImageUrl(attUrl, fileName: attName)) {
      return attUrl;
    }
    return null;
  }

  String? _extractDocumentImageUrl(DocumentModel doc) {
    for (final att in doc.effectiveAttachments) {
      if (att.fileUrl.isNotEmpty &&
          (att.isImage ||
              LocalNotificationService.isImageUrl(
                att.fileUrl,
                fileName: att.fileName,
                mimeType: att.mimeType,
              ))) {
        return att.fileUrl;
      }
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _setupRealtime();
      await LocalNotificationService.requestPermissions();
      if (!mounted) return;
      final userId = Supabase.instance.client.auth.currentSession?.user.id;
      if (userId != null) {
        _loadAlertedIds(userId);
        unawaited(StudentSeenService.preloadAll(userId));
        unawaited(LocalNotificationService.syncDeviceToken(userId).catchError((_) {}));
      }
      await Future.delayed(const Duration(milliseconds: 1000));
      if (mounted) {
        _syncExistingNotificationIdsAsAlerted();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _periodicCatchUpTimer?.cancel();
    _tearDownRealtime();
    super.dispose();
  }

  void _tearDownRealtime() {
    if (_globalRealtimeChannel != null) {
      try {
        Supabase.instance.client.removeChannel(_globalRealtimeChannel!);
      } catch (_) {}
      _globalRealtimeChannel = null;
      _subscribedUserId = null;
    }
  }

  String? get _currentSchoolId {
    final auth = ref.read(authProvider);
    final ctx = ref.read(studentContextProvider).valueOrNull;
    return ctx?.schoolId ?? auth.user?.schoolId ?? auth.enrollment?.classInfo?.schoolId;
  }

  String? get _currentClassId {
    final auth = ref.read(authProvider);
    final ctx = ref.read(studentContextProvider).valueOrNull;
    return ctx?.classId ?? auth.enrollment?.classId;
  }

  String? get _currentGroupId {
    final auth = ref.read(authProvider);
    final ctx = ref.read(studentContextProvider).valueOrNull;
    return ctx?.groupId ?? auth.enrollment?.groupId;
  }

  void _setupRealtime() {
    try {
      if (!mounted) return;
      final supabase = Supabase.instance.client;
      final session = supabase.auth.currentSession;
      if (session == null) return;
      final userId = session.user.id;

      if (_subscribedUserId == userId && _globalRealtimeChannel != null) {
        return; // already subscribed for this user
      }

      _tearDownRealtime();
      _subscribedUserId = userId;

      if (LocalNotificationService.hasRequestedPermissions) {
        // Sync FCM device token for background push notifications
        unawaited(
          LocalNotificationService.syncDeviceToken(userId).catchError((_) {}),
        );
      }

      _globalRealtimeChannel =
          supabase.channel('student_portal_realtime_shell_$userId');

      // 1. Global announcements (Notifications)
      _globalRealtimeChannel?.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'announcements_global',
        callback: (payload) {
          if (!mounted) return;
          final isDelete = payload.eventType == PostgresChangeEvent.delete;
          final record = isDelete ? payload.oldRecord : payload.newRecord;
          final mySchoolId = _currentSchoolId;
          final recSchoolId = record['school_id']?.toString();
          final recId = record['id']?.toString();
          if (mySchoolId != null &&
              recSchoolId != null &&
              recSchoolId.isNotEmpty &&
              recSchoolId != mySchoolId) {
            return;
          }
          if (isDelete && (recSchoolId == null || recSchoolId.isEmpty)) {
            final known = ref.read(globalAnnouncementsProvider).valueOrNull;
            if (known == null || recId == null || !known.any((a) => a.id == recId)) {
              return;
            }
          }

          debugPrint('Realtime Shell: announcements_global updated -> refreshing');
          ref.invalidate(globalAnnouncementsProvider);

          if (payload.eventType == PostgresChangeEvent.insert) {
            final title =
                record['title']?.toString().trim().isNotEmpty == true
                    ? record['title']!.toString().trim()
                    : 'Nouvelle notification';
            final body = record['body']?.toString().trim() ?? '';
            final message =
                body.isNotEmpty ? body : 'Nouvelle notification disponible';
            final route = recId != null && recId.isNotEmpty
                ? '/notifications?id=$recId'
                : '/notifications';
            final dedupKey = recId != null && recId.isNotEmpty
                ? 'announcements_global:$recId'
                : null;

            if (recId != null) _markAsAlerted(userId, recId);

            LocalNotificationService.showNotification(
              id: LocalNotificationService.stableNotificationId(
                  dedupKey ?? '$title|$message|$route'),
              title: title,
              body: message,
              routePayload: route,
              dedupKey: dedupKey,
              imageUrl: _extractAnnouncementImageUrl(record),
            );
          }
        },
      );

      // 2. Class messages (Messages)
      _globalRealtimeChannel?.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'announcements_class',
        callback: (payload) {
          if (!mounted) return;
          final isDelete = payload.eventType == PostgresChangeEvent.delete;
          final record = isDelete ? payload.oldRecord : payload.newRecord;
          final mySchoolId = _currentSchoolId;
          final recSchoolId = record['school_id']?.toString();
          final recId = record['id']?.toString();
          if (mySchoolId != null &&
              recSchoolId != null &&
              recSchoolId.isNotEmpty &&
              recSchoolId != mySchoolId) {
            return;
          }

          final myClassId = _currentClassId;
          final recClassId = record['class_id']?.toString();
          if (myClassId != null &&
              recClassId != null &&
              recClassId.isNotEmpty &&
              recClassId != myClassId) {
            return;
          }
          if (isDelete && (recClassId == null || recClassId.isEmpty)) {
            final known = ref.read(classMessagesProvider).valueOrNull;
            if (known == null || recId == null || !known.any((m) => m.id == recId)) {
              return;
            }
          }

          final recPayload = record['payload'];
          String? targetStudentId;
          if (recPayload is Map) {
            targetStudentId = recPayload['target_student_id']?.toString();
            if (targetStudentId != null &&
                targetStudentId.isNotEmpty &&
                targetStudentId != userId) {
              return;
            }
          }

          debugPrint('Realtime Shell: announcements_class updated -> refreshing');
          ref.invalidate(classMessagesProvider);

          if (payload.eventType == PostgresChangeEvent.insert) {
            final rawTitle = record['title']?.toString().trim() ?? '';
            final title = rawTitle.isNotEmpty
                ? rawTitle
                : (targetStudentId != null && targetStudentId.isNotEmpty
                    ? 'Nouveau message'
                    : 'Nouveau message de classe');
            final cleanBody = (record['body']?.toString() ?? '')
                .replaceFirst(RegExp(r'^\*\*@[^*]+\*\*\s*'), '')
                .trim();
            final message = cleanBody.isNotEmpty
                ? cleanBody
                : 'Nouveau message disponible';
            final route = recId != null && recId.isNotEmpty
                ? '/messages?id=$recId'
                : '/messages';
            final dedupKey = recId != null && recId.isNotEmpty
                ? 'announcements_class:$recId'
                : null;

            if (recId != null) _markAsAlerted(userId, recId);

            LocalNotificationService.showNotification(
              id: LocalNotificationService.stableNotificationId(
                  dedupKey ?? '$title|$message|$route'),
              title: title,
              body: message,
              routePayload: route,
              dedupKey: dedupKey,
              imageUrl: _extractAnnouncementImageUrl(record),
            );
          }
        },
      );

      // 3. Student personal announcements (Messages ciblés)
      _globalRealtimeChannel?.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'announcements_student',
        callback: (payload) {
          if (!mounted) return;
          final isDelete = payload.eventType == PostgresChangeEvent.delete;
          final record = isDelete ? payload.oldRecord : payload.newRecord;
          final recId = record['id']?.toString();
          final recStudentId = record['student_id']?.toString() ??
              (record['payload'] is Map ? record['payload']['target_student_id']?.toString() : null);
          if (recStudentId != null && recStudentId.isNotEmpty && recStudentId != userId) {
            return;
          }
          if (isDelete && (recStudentId == null || recStudentId.isEmpty)) {
            final knownClass = ref.read(classMessagesProvider).valueOrNull ?? const [];
            final knownGlobal = ref.read(globalAnnouncementsProvider).valueOrNull ?? const [];
            final found = recId != null &&
                (knownClass.any((m) => m.id == recId) ||
                    knownGlobal.any((a) => a.id == recId));
            if (!found) return;
          }

          debugPrint('Realtime Shell: announcements_student updated -> refreshing');
          ref.invalidate(classMessagesProvider);
          ref.invalidate(globalAnnouncementsProvider);

          if (payload.eventType == PostgresChangeEvent.insert) {
            final title = record['title']?.toString().trim().isNotEmpty == true
                ? record['title']!.toString().trim()
                : 'Nouveau message personnel';
            final body = record['body']?.toString().trim() ?? '';
            final message = body.isNotEmpty ? body : 'Nouveau message disponible';
            final route = recId != null && recId.isNotEmpty ? '/messages?id=$recId' : '/messages';
            final dedupKey = recId != null && recId.isNotEmpty ? 'announcements_student:$recId' : null;

            if (recId != null) _markAsAlerted(userId, recId);

            LocalNotificationService.showNotification(
              id: LocalNotificationService.stableNotificationId(
                  dedupKey ?? '$title|$message|$route'),
              title: title,
              body: message,
              routePayload: route,
              dedupKey: dedupKey,
              imageUrl: _extractAnnouncementImageUrl(record),
            );
          }
        },
      );

      // 4. Suggestions & Replies (suggestionsProvider handles its own filtered channel;
      // shell listener only verifies replies belong to this student to fire OS notification)
      _globalRealtimeChannel?.onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'suggestion_replies',
        callback: (payload) async {
          if (!mounted) return;
          final record = payload.newRecord;
          final suggestionId = record['suggestion_id']?.toString();
          if (suggestionId == null || suggestionId.isEmpty) return;

          try {
            final suggestion = await supabase
                .from('suggestions')
                .select('student_id')
                .eq('id', suggestionId)
                .maybeSingle();
            if (!mounted) return;
            if (suggestion == null ||
                suggestion['student_id']?.toString() != userId) {
              return;
            }
          } catch (_) {
            return;
          }

          debugPrint('Realtime Shell: suggestion_replies insert verified -> notifying');
          ref.invalidate(suggestionsProvider);

          final text = (record['reply_text'] ??
                  record['body'] ??
                  record['message'] ??
                  '')
              .toString()
              .trim();
          final message = text.isNotEmpty
              ? text
              : 'L\'administration a répondu à votre suggestion.';
          final recId = record['id']?.toString();
          final dedupKey = recId != null && recId.isNotEmpty
              ? 'suggestion_replies:$recId'
              : null;

          LocalNotificationService.showNotification(
            id: LocalNotificationService.stableNotificationId(
                dedupKey ?? 'Réponse à votre suggestion|$message|/suggestions'),
            title: 'Réponse à votre suggestion',
            body: message,
            routePayload: '/suggestions',
            dedupKey: dedupKey,
          );
        },
      );

      // 5. Documents
      _globalRealtimeChannel?.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'documents',
        callback: (payload) {
          if (!mounted) return;
          final isDelete = payload.eventType == PostgresChangeEvent.delete;
          final record = isDelete ? payload.oldRecord : payload.newRecord;
          final recId = record['id']?.toString();
          if (isDelete) {
            final knownDocs = ref.read(allStudentDocumentsProvider).valueOrNull;
            if (knownDocs == null || recId == null || !knownDocs.any((d) => d.id == recId)) {
              return;
            }
            ref.invalidate(allStudentDocumentsProvider);
            return;
          }

          final mySchoolId = _currentSchoolId;
          final recSchoolId = record['school_id']?.toString();
          if (mySchoolId != null &&
              recSchoolId != null &&
              recSchoolId.isNotEmpty &&
              recSchoolId != mySchoolId) {
            return;
          }

          final doc = DocumentModel.fromJson(record);
          if (!doc.isVisibleToStudent(
            userId: userId,
            classId: _currentClassId,
            groupId: _currentGroupId,
          )) {
            return;
          }

          debugPrint('Realtime Shell: documents updated -> refreshing');
          ref.invalidate(allStudentDocumentsProvider);

          if (payload.eventType == PostgresChangeEvent.insert &&
              WidgetsBinding.instance.lifecycleState ==
                  AppLifecycleState.resumed) {
            final rawTitle = record['title']?.toString().trim() ?? '';
            final displayDocTitle =
                doc.displayTitle.isNotEmpty ? doc.displayTitle : rawTitle;
            final title =
                'Nouveau document : ${displayDocTitle.isNotEmpty ? displayDocTitle : 'Document'}';
            final cleanDesc = doc.cleanDescription ?? '';
            final attCount = doc.effectiveAttachments.length;
            final message = cleanDesc.isNotEmpty
                ? cleanDesc
                : (attCount > 1
                    ? '$attCount fichiers partagés.'
                    : 'Un nouveau document a été partagé.');
            final recId = record['id']?.toString();
            final route = recId != null && recId.isNotEmpty
                ? '/documents?id=$recId'
                : '/documents';
            final dedupKey =
                recId != null && recId.isNotEmpty ? 'documents:$recId' : null;

            if (recId != null) _markAsAlerted(userId, recId);

            LocalNotificationService.showNotification(
              id: LocalNotificationService.stableNotificationId(
                  dedupKey ?? '$title|$message|$route'),
              title: title,
              body: message,
              routePayload: route,
              dedupKey: dedupKey,
              imageUrl: _extractDocumentImageUrl(doc),
            );
          }
        },
      );

      // 6. School branding updates (logo_url, name)
      _globalRealtimeChannel?.onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'schools',
        callback: (payload) {
          if (!mounted) return;
          final mySchoolId = _currentSchoolId;
          final recSchoolId = payload.newRecord['id']?.toString();
          if (mySchoolId == null || recSchoolId == null || recSchoolId != mySchoolId) {
            return;
          }
          debugPrint('Realtime Shell: school branding updated -> refreshing');
          ref.invalidate(schoolProvider);
        },
      );

      // 7. Payments & Overdue installments (Mon Solde)
      _globalRealtimeChannel?.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'payments',
        callback: (payload) async {
          if (!mounted) return;
          final isDelete = payload.eventType == PostgresChangeEvent.delete;
          final record = isDelete ? payload.oldRecord : payload.newRecord;
          final recId = record['id']?.toString() ?? '';
          final mySchoolId = _currentSchoolId;
          final recSchoolId = record['school_id']?.toString();
          if (mySchoolId != null &&
              recSchoolId != null &&
              recSchoolId.isNotEmpty &&
              recSchoolId != mySchoolId) {
            return;
          }
          final recStudentId = record['student_id']?.toString();
          if (recStudentId != null &&
              recStudentId.isNotEmpty &&
              recStudentId != userId) {
            return;
          }
          if (recStudentId == null || recStudentId.isEmpty) {
            final knownPlans = ref.read(paymentsDataProvider).valueOrNull;
            final knownInstallment = knownPlans != null &&
                recId.isNotEmpty &&
                knownPlans.any((p) => p.payments.any((i) => i.id == recId));
            if (!knownInstallment) return;
          }

          debugPrint('Realtime Shell: payments updated -> refreshing');
          ref.invalidate(paymentsDataProvider);

          if (payload.eventType == PostgresChangeEvent.insert ||
              payload.eventType == PostgresChangeEvent.update) {
            final newStatus = record['status']?.toString().toLowerCase() ?? '';
            final oldStatus =
                payload.oldRecord['status']?.toString().toLowerCase() ?? '';
            final statusChanged =
                payload.eventType == PostgresChangeEvent.insert ||
                    newStatus != oldStatus;
            if (!statusChanged) return;

            final rawAmount = (record['amount'] as num?)?.toDouble() ?? 0;
            final amountStr = rawAmount == rawAmount.roundToDouble()
                ? rawAmount.toStringAsFixed(0)
                : rawAmount.toStringAsFixed(2);

            if (newStatus == 'paid') {
              final dedupKey = recId.isNotEmpty ? 'payments:$recId:paid' : null;
              await LocalNotificationService.showNotification(
                id: LocalNotificationService.stableNotificationId(
                    dedupKey ?? 'payment_paid_$recId'),
                title: 'Paiement confirmé',
                body:
                    'Votre échéance de $amountStr DT a été marquée comme payée.',
                routePayload: '/mon-solde',
                dedupKey: dedupKey,
              );
            } else if (newStatus == 'overdue') {
              final dedupKey =
                  recId.isNotEmpty ? 'payments:$recId:overdue' : null;
              await LocalNotificationService.showNotification(
                id: LocalNotificationService.stableNotificationId(
                    dedupKey ?? 'payment_overdue_$recId'),
                title: 'Échéance en retard',
                body:
                    'Une échéance de $amountStr DT est en retard de paiement.',
                routePayload: '/mon-solde',
                dedupKey: dedupKey,
              );
            }
          }
        },
      );

      _globalRealtimeChannel?.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'payment_plans',
        callback: (payload) {
          if (!mounted) return;
          final isDelete = payload.eventType == PostgresChangeEvent.delete;
          final record = isDelete ? payload.oldRecord : payload.newRecord;
          final recId = record['id']?.toString() ?? '';
          final mySchoolId = _currentSchoolId;
          final recSchoolId = record['school_id']?.toString();
          if (mySchoolId != null &&
              recSchoolId != null &&
              recSchoolId.isNotEmpty &&
              recSchoolId != mySchoolId) {
            return;
          }
          final myEnrollmentId = ref.read(authProvider).enrollment?.id;
          final recEnrollmentId = record['enrollment_id']?.toString();
          if (myEnrollmentId != null &&
              recEnrollmentId != null &&
              recEnrollmentId.isNotEmpty &&
              recEnrollmentId != myEnrollmentId) {
            return;
          }
          if (recEnrollmentId == null || recEnrollmentId.isEmpty) {
            final knownPlans = ref.read(paymentsDataProvider).valueOrNull;
            final knownPlan = knownPlans != null &&
                recId.isNotEmpty &&
                knownPlans.any((p) => p.planId == recId);
            if (!knownPlan) return;
          }
          ref.invalidate(paymentsDataProvider);
        },
      );

      // 8. Timetable updates (Emploi du temps)
      _globalRealtimeChannel?.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'timetable_slots',
        callback: (payload) async {
          if (!mounted) return;
          final isDelete = payload.eventType == PostgresChangeEvent.delete;
          final record = isDelete ? payload.oldRecord : payload.newRecord;
          final mySchoolId = _currentSchoolId;
          final recSchoolId = record['school_id']?.toString();
          if (mySchoolId != null &&
              recSchoolId != null &&
              recSchoolId.isNotEmpty &&
              recSchoolId != mySchoolId) {
            return;
          }

          final offeringId = record['subject_offering_id']?.toString();
          String? slotClassId;
          if (offeringId != null && offeringId.isNotEmpty) {
            try {
              final off = await supabase
                  .from('subject_offerings')
                  .select('class_id')
                  .eq('id', offeringId)
                  .maybeSingle();
              slotClassId = off?['class_id']?.toString();
            } catch (_) {}
          }
          if (!mounted) return;

          final myClassId = _currentClassId;
          if (myClassId != null &&
              (slotClassId == null ||
                  slotClassId.isEmpty ||
                  slotClassId != myClassId)) {
            if (!isDelete || recSchoolId != mySchoolId) {
              return;
            }
          }

          debugPrint('Realtime Shell: timetable_slots updated -> refreshing');
          ref.invalidate(timetableProvider);
          ref.invalidate(emploi.timetableProvider);
          ref.invalidate(emploi.isExamPeriodProvider);

          if (isDelete || (myClassId != null && slotClassId != myClassId)) {
            return;
          }

          final bucket =
              DateTime.now().toUtc().millisecondsSinceEpoch ~/ 15000;
          final classKey = slotClassId ?? myClassId ?? mySchoolId ?? 'tt';
          final dedupKey = 'timetable:$classKey:$bucket';
          await LocalNotificationService.showNotification(
            id: LocalNotificationService.stableNotificationId(dedupKey),
            title: 'Emploi du temps mis à jour',
            body: 'Votre emploi du temps a été mis à jour.',
            routePayload: '/emploi',
            dedupKey: dedupKey,
          );
        },
      );

      // 9. Saved Grades / Exam Notes (Résultats)
      _globalRealtimeChannel?.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'grades',
        callback: (payload) async {
          if (!mounted) return;
          final isDelete = payload.eventType == PostgresChangeEvent.delete;
          final record = isDelete ? payload.oldRecord : payload.newRecord;
          final mySchoolId = _currentSchoolId;
          final recSchoolId = record['school_id']?.toString();
          if (mySchoolId != null &&
              recSchoolId != null &&
              recSchoolId.isNotEmpty &&
              recSchoolId != mySchoolId) {
            return;
          }
          final myEnrollmentId = ref.read(authProvider).enrollment?.id;
          final recEnrollmentId = record['enrollment_id']?.toString();
          if (myEnrollmentId != null &&
              recEnrollmentId != null &&
              recEnrollmentId.isNotEmpty &&
              recEnrollmentId != myEnrollmentId) {
            return;
          }
          if ((recEnrollmentId == null || recEnrollmentId.isEmpty) &&
              (recSchoolId == null || recSchoolId.isEmpty)) {
            return;
          }
          if (isDelete &&
              myEnrollmentId != null &&
              recEnrollmentId != myEnrollmentId) {
            return;
          }

          debugPrint('Realtime Shell: grades updated -> refreshing');
          ref.invalidate(gradesProvider);

          if (payload.eventType == PostgresChangeEvent.insert ||
              payload.eventType == PostgresChangeEvent.update) {
            final newVal = (record['grade_value'] as num?)?.toDouble();
            if (newVal == null) return;
            final oldVal =
                (payload.oldRecord['grade_value'] as num?)?.toDouble();
            final newStatus = record['status']?.toString() ?? '';
            final oldStatus = payload.oldRecord['status']?.toString() ?? '';
            if (payload.eventType == PostgresChangeEvent.update &&
                newVal == oldVal &&
                newStatus == oldStatus) {
              return;
            }

            final recId = record['id']?.toString() ?? '';
            final gradeStr = newVal == newVal.roundToDouble()
                ? newVal.toStringAsFixed(0)
                : newVal.toStringAsFixed(2);
            String label = 'Nouvelle note : $gradeStr/20';
            try {
              final offId = record['subject_offering_id']?.toString();
              final compId = record['component_id']?.toString();
              if (offId != null && offId.isNotEmpty) {
                final offRow = await supabase
                    .from('subject_offerings')
                    .select('subjects(name)')
                    .eq('id', offId)
                    .maybeSingle();
                final subjName =
                    (offRow?['subjects'] as Map?)?['name']?.toString().trim();
                String? compName;
                if (compId != null && compId.isNotEmpty) {
                  final compRow = await supabase
                      .from('grade_components')
                      .select('display_name, exam_type_code, name')
                      .eq('id', compId)
                      .maybeSingle();
                  compName = (compRow?['display_name'] ??
                          compRow?['exam_type_code'] ??
                          compRow?['name'])
                      ?.toString()
                      .trim();
                }
                if (subjName != null && subjName.isNotEmpty) {
                  label = (compName != null && compName.isNotEmpty)
                      ? '$subjName ($compName) : $gradeStr/20'
                      : '$subjName : $gradeStr/20';
                }
              }
            } catch (_) {}
            if (!mounted) return;

            final offKey =
                record['subject_offering_id']?.toString() ?? 'grade';
            final dedupKey = recId.isNotEmpty
                ? 'grades:$recId:$gradeStr'
                : 'grades:$offKey:$gradeStr';
            await LocalNotificationService.showNotification(
              id: LocalNotificationService.stableNotificationId(dedupKey),
              title: 'Nouvelle note publiée',
              body: label,
              routePayload: '/resultats',
              dedupKey: dedupKey,
            );
          }
        },
      );

      _globalRealtimeChannel?.subscribe((status, error) async {
        debugPrint(
          'Realtime Shell subscription status: $status, error: $error',
        );
        if (status == RealtimeSubscribeStatus.channelError && error != null) {
          final errStr = error.toString().toLowerCase();
          if (errStr.contains('jwt') || errStr.contains('expired') || errStr.contains('token')) {
            debugPrint('Realtime Shell: Token expired, refreshing session...');
            try {
              final response = await Supabase.instance.client.auth.refreshSession();
              if (response.session != null && mounted) {
                debugPrint('Realtime Shell: Session refreshed successfully');
              }
            } catch (e) {
              debugPrint('Realtime Shell: Failed to refresh session: $e');
            }
          }
        }
      });
    } catch (e) {
      debugPrint('Realtime shell setup error: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _lastPausedAt ??= DateTime.now();
      return;
    }
    if (state == AppLifecycleState.resumed) {
      final now = DateTime.now();
      final pausedAt = _lastPausedAt;
      _lastPausedAt = null;
      final wasMeaningfullyBackgrounded =
          pausedAt != null && now.difference(pausedAt) >= const Duration(seconds: 30);
      if (!wasMeaningfullyBackgrounded) {
        return;
      }
      if (_lastResumeSync == null ||
          now.difference(_lastResumeSync!) >= const Duration(seconds: 60)) {
        _lastResumeSync = now;
        final userId = Supabase.instance.client.auth.currentSession?.user.id;
        if (userId != null && LocalNotificationService.hasRequestedPermissions) {
          unawaited(
            LocalNotificationService.syncDeviceToken(userId).catchError((_) {}),
          );
        }
        if (!mounted) return;
        unawaited(ref.read(authProvider.notifier).checkAccessStatusSilently());
        ref.invalidate(semestersProvider);
        ref.invalidate(schoolProvider);
        ref.invalidate(globalAnnouncementsProvider);
        ref.invalidate(classMessagesProvider);
        ref.invalidate(allStudentDocumentsProvider);
        ref.invalidate(suggestionsProvider);
        ref.invalidate(paymentsDataProvider);
        ref.invalidate(timetableProvider);
        ref.invalidate(emploi.timetableProvider);
        ref.invalidate(emploi.isExamPeriodProvider);
        ref.invalidate(gradesProvider);
        Future.delayed(const Duration(milliseconds: 1200), () {
          if (mounted) {
            _syncExistingNotificationIdsAsAlerted();
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Listen for auth status transitions only to connect/disconnect realtime
    ref.listen<bool>(
      authProvider.select((s) => s.isAuthenticated),
      (_, isAuthenticated) {
        if (isAuthenticated) {
          _setupRealtime();
        } else {
          _tearDownRealtime();
        }
      },
    );

    return widget.child;
  }
}

class MainShellScreen extends StatelessWidget {
  final Widget child;
  final int currentIndex;

  const MainShellScreen({
    super.key,
    required this.child,
    required this.currentIndex,
  });

  @override
  Widget build(BuildContext context) {
    return RealtimeNotificationWrapper(
      child: Scaffold(
        extendBody: true,
        body: child,
        bottomNavigationBar: BubbleNavBar(currentIndex: currentIndex),
      ),
    );
  }
}


