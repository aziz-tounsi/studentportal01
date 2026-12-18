import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/router/app_router.dart';
import '../providers/auth_provider.dart';
import '../providers/suggestions_badge_provider.dart';
import '../providers/suggestions_provider.dart';
import 'feedback_pill.dart';

/// App-wide Realtime bridge for student suggestions & replies.
/// Combines low-latency Broadcast + PostgresChanges + lifecycle poll fallback
/// so new student suggestions appear instantly on Admin Dashboard & SuggestionsScreen.
class AdminSuggestionsRealtimeBridge extends ConsumerStatefulWidget {
  final Widget child;
  const AdminSuggestionsRealtimeBridge({super.key, required this.child});

  @override
  ConsumerState<AdminSuggestionsRealtimeBridge> createState() =>
      _AdminSuggestionsRealtimeBridgeState();
}

class _AdminSuggestionsRealtimeBridgeState
    extends ConsumerState<AdminSuggestionsRealtimeBridge>
    with WidgetsBindingObserver {
  RealtimeChannel? _broadcastChannel;
  RealtimeChannel? _postgresChannel;
  Timer? _syncTimer;
  Timer? _reconnectTimer;
  String? _subscribedScopeKey;
  final Set<String> _knownPendingIds = <String>{};
  bool _seeded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncSubscription();
    });
  }

  @override
  void didUpdateWidget(covariant AdminSuggestionsRealtimeBridge oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncSubscription();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reconnectIfNeeded();
      unawaited(_pollSuggestions(notifyNew: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _teardown();
    super.dispose();
  }

  void _teardown() {
    _syncTimer?.cancel();
    _syncTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final bCh = _broadcastChannel;
    final pCh = _postgresChannel;
    _broadcastChannel = null;
    _postgresChannel = null;
    _subscribedScopeKey = null;
    _seeded = false;
    _knownPendingIds.clear();
    if (bCh != null) {
      try {
        Supabase.instance.client.removeChannel(bCh);
      } catch (_) {}
    }
    if (pCh != null) {
      try {
        Supabase.instance.client.removeChannel(pCh);
      } catch (_) {}
    }
  }

  void _scheduleReconnect() {
    if (!mounted || _reconnectTimer != null) return;
    _reconnectTimer = Timer(const Duration(seconds: 3), () {
      _reconnectTimer = null;
      if (!mounted) return;
      _subscribedScopeKey = null;
      _syncSubscription();
    });
  }

  void _reconnectIfNeeded() {
    _subscribedScopeKey = null;
    _syncSubscription();
  }

  void _syncSubscription() {
    if (!mounted) return;
    final auth = ref.read(authProvider);
    final user = auth.user;
    if (!auth.isAuthenticated || user == null) {
      _teardown();
      return;
    }

    final isSuper = user.role.toLowerCase() == 'super_admin';
    final schoolId = user.schoolId;
    if (!isSuper && (schoolId == null || schoolId.isEmpty)) {
      _teardown();
      return;
    }

    final scopeKey = '${user.id}|${isSuper ? "super" : schoolId}';
    if (_subscribedScopeKey == scopeKey &&
        (_broadcastChannel != null || _postgresChannel != null)) {
      return;
    }

    _teardown();
    _subscribedScopeKey = scopeKey;

    try {
      final supabase = Supabase.instance.client;
      unawaited(_pollSuggestions(notifyNew: false));

      if (schoolId != null && schoolId.isNotEmpty) {
        final bChannel = supabase.channel('school_suggestions_$schoolId');
        bChannel
            .onBroadcast(
              event: 'suggestion_created',
              callback: (payload) => _handleSuggestionRecord(
                payload,
                expectedSchoolId: schoolId,
                isSuper: isSuper,
                isCreate: true,
              ),
            )
            .subscribe((status, [error]) {
              if (status == RealtimeSubscribeStatus.channelError ||
                  status == RealtimeSubscribeStatus.timedOut) {
                debugPrint('Suggestions broadcast $status ($error); reconnecting...');
                _scheduleReconnect();
              }
            });
        _broadcastChannel = bChannel;
      }

      final pChannel = supabase.channel('admin_global_suggestions_${user.id}');
      pChannel
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'suggestions',
            filter: (!isSuper && schoolId != null)
                ? PostgresChangeFilter(
                    type: PostgresChangeFilterType.eq,
                    column: 'school_id',
                    value: schoolId,
                  )
                : null,
            callback: (payload) {
              if (!mounted) return;
              if (payload.eventType == PostgresChangeEvent.delete) {
                final oldId = payload.oldRecord['id']?.toString();
                if (!isSuper &&
                    payload.oldRecord['school_id']?.toString() != schoolId) {
                  return;
                }
                if (oldId != null && _knownPendingIds.remove(oldId)) {
                  ref
                      .read(livePendingSuggestionsCountProvider.notifier)
                      .setCount(_knownPendingIds.length);
                }
                ref.invalidate(pendingSuggestionsCountProvider);
                ref.invalidate(suggestionsProvider);
                return;
              }

              _handleSuggestionRecord(
                payload.newRecord,
                expectedSchoolId: schoolId,
                isSuper: isSuper,
                isCreate: payload.eventType == PostgresChangeEvent.insert,
              );
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'suggestion_replies',
            filter: (!isSuper && schoolId != null)
                ? PostgresChangeFilter(
                    type: PostgresChangeFilterType.eq,
                    column: 'school_id',
                    value: schoolId,
                  )
                : null,
            callback: (_) {
              if (!mounted) return;
              ref.invalidate(suggestionsProvider);
              ref.invalidate(pendingSuggestionsCountProvider);
            },
          )
          .subscribe((status, [error]) {
            if (status == RealtimeSubscribeStatus.channelError ||
                status == RealtimeSubscribeStatus.timedOut) {
              debugPrint('Suggestions PostgresChanges $status ($error)');
            }
          });
      _postgresChannel = pChannel;

      _syncTimer = Timer.periodic(
        const Duration(seconds: 20),
        (_) => unawaited(_pollSuggestions(notifyNew: true)),
      );
    } catch (e) {
      debugPrint('AdminSuggestionsRealtimeBridge error: $e');
    }
  }

  void _handleSuggestionRecord(
    Map<String, dynamic> rec, {
    required String? expectedSchoolId,
    required bool isSuper,
    required bool isCreate,
  }) {
    if (!mounted) return;
    if (!isSuper &&
        expectedSchoolId != null &&
        rec['school_id']?.toString() != expectedSchoolId) {
      return;
    }

    final id = rec['id']?.toString();
    final isUnread = isUnreadSuggestionRecord(rec);

    if (id != null && id.isNotEmpty) {
      if (isUnread && _knownPendingIds.add(id)) {
        ref
            .read(livePendingSuggestionsCountProvider.notifier)
            .setCount(_knownPendingIds.length);
        final studentName = (rec['student_name']?.toString() ?? '').trim();
        final subject = (rec['subject'] ?? rec['title'] ?? '').toString().trim();
        final label = studentName.isNotEmpty
            ? (subject.isNotEmpty ? '$studentName — $subject' : studentName)
            : (subject.isNotEmpty ? subject : 'un élève');
        if (isCreate || _seeded) {
          _showLiveNotification(label);
        }
      } else if (!isUnread && _knownPendingIds.remove(id)) {
        ref
            .read(livePendingSuggestionsCountProvider.notifier)
            .setCount(_knownPendingIds.length);
      }
    }

    ref.invalidate(pendingSuggestionsCountProvider);
    ref.invalidate(suggestionsProvider);
  }

  Future<void> _pollSuggestions({required bool notifyNew}) async {
    if (!mounted) return;
    final auth = ref.read(authProvider);
    final user = auth.user;
    if (!auth.isAuthenticated || user == null) return;

    final isSuper = user.role.toLowerCase() == 'super_admin';
    final schoolId = user.schoolId;
    if (!isSuper && (schoolId == null || schoolId.isEmpty)) return;

    try {
      final supabase = Supabase.instance.client;
      var query = supabase
          .from('suggestions')
          .select(
            'id, student_name, subject, title, status, is_read, suggestion_type, content, body, message',
          );
      if (!isSuper && schoolId != null) {
        query = query.eq('school_id', schoolId);
      }
      final rows = (await query) as List;
      if (!mounted) return;

      final currentIds = <String>{};
      final newlyArrived = <Map<String, dynamic>>[];

      for (final raw in rows) {
        if (raw is! Map) continue;
        if (!isUnreadSuggestionRecord(raw)) continue;
        final id = raw['id']?.toString();
        if (id == null || id.isEmpty) continue;
        currentIds.add(id);
        if (_seeded && notifyNew && !_knownPendingIds.contains(id)) {
          newlyArrived.add(Map<String, dynamic>.from(raw));
        }
      }

      final hadDifference =
          currentIds.length != _knownPendingIds.length ||
          !_knownPendingIds.containsAll(currentIds);

      _knownPendingIds
        ..clear()
        ..addAll(currentIds);
      _seeded = true;

      if (hadDifference) {
        ref
            .read(livePendingSuggestionsCountProvider.notifier)
            .setCount(_knownPendingIds.length);
        ref.invalidate(pendingSuggestionsCountProvider);
        ref.invalidate(suggestionsProvider);
      }

      if (newlyArrived.isNotEmpty) {
        final first = newlyArrived.first;
        final name = (first['student_name']?.toString() ?? '').trim();
        final subject =
            (first['subject'] ?? first['title'] ?? '').toString().trim();
        final label = newlyArrived.length > 1
            ? '${newlyArrived.length} nouvelles suggestions'
            : (name.isNotEmpty
                ? (subject.isNotEmpty ? '$name — $subject' : name)
                : (subject.isNotEmpty ? subject : 'un élève'));
        _showLiveNotification(label);
      }
    } catch (_) {}
  }

  void _showLiveNotification(String label) {
    final navCtx = adminRootNavigatorKey.currentContext;
    final overlay = adminRootNavigatorKey.currentState?.overlay;
    if (navCtx == null || !navCtx.mounted || overlay == null || !overlay.mounted) {
      return;
    }

    FeedbackPill.show(
      navCtx,
      message: 'Nouvelle suggestion : $label',
      type: FeedbackPillType.info,
      duration: const Duration(seconds: 6),
      actionLabel: 'Voir',
      overlayState: overlay,
      onAction: () => ref.read(routerProvider).go('/suggestions'),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AdminAuthState>(authProvider, (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncSubscription();
      });
    });
    return widget.child;
  }
}
