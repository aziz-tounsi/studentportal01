import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/router/app_router.dart';
import '../providers/auth_provider.dart';
import '../providers/password_reset_badge_provider.dart';
import '../providers/users_provider.dart';
import 'feedback_pill.dart';

/// App-wide Realtime bridge for student password reset requests.
/// Uses direct Supabase Realtime Broadcast (< 80ms) as primary push channel
/// backed by Postgres Changes & lifecycle sync so badge counts, request tables,
/// and notification pills update instantaneously on any admin route.
class AdminPasswordResetRealtimeBridge extends ConsumerStatefulWidget {
  final Widget child;
  const AdminPasswordResetRealtimeBridge({super.key, required this.child});

  @override
  ConsumerState<AdminPasswordResetRealtimeBridge> createState() =>
      _AdminPasswordResetRealtimeBridgeState();
}

class _AdminPasswordResetRealtimeBridgeState
    extends ConsumerState<AdminPasswordResetRealtimeBridge>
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
  void didUpdateWidget(covariant AdminPasswordResetRealtimeBridge oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncSubscription();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reconnectIfNeeded();
      unawaited(_pollPendingChanges(notifyNew: true));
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
      unawaited(_pollPendingChanges(notifyNew: false));

      // 1. Primary low-latency WebSocket Broadcast channel (sub-100ms, zero WAL/RLS lag)
      if (schoolId != null && schoolId.isNotEmpty) {
        final bChannel = supabase.channel('school_pwd_resets_$schoolId');
        bChannel
            .onBroadcast(
              event: 'password_reset_created',
              callback: (payload) => _handleEventRecord(
                payload,
                expectedSchoolId: schoolId,
                isSuper: isSuper,
                isCreate: true,
              ),
            )
            .onBroadcast(
              event: 'password_reset_updated',
              callback: (payload) => _handleEventRecord(
                payload,
                expectedSchoolId: schoolId,
                isSuper: isSuper,
                isCreate: false,
              ),
            )
            .subscribe((status, [error]) {
              if (status == RealtimeSubscribeStatus.channelError ||
                  status == RealtimeSubscribeStatus.timedOut) {
                debugPrint('Broadcast channel $status ($error); reconnecting...');
                _scheduleReconnect();
              }
            });
        _broadcastChannel = bChannel;
      }

      // 2. Secondary Postgres Changes channel (covers direct SQL/RPC writes & deletions)
      final pChannel = supabase.channel('admin_global_pwd_resets_${user.id}');
      pChannel
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'password_reset_requests',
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
                      .read(livePendingResetCountProvider.notifier)
                      .setCount(_knownPendingIds.length);
                }
                ref.invalidate(pendingPasswordResetCountProvider);
                ref.invalidate(passwordResetRequestsProvider);
                return;
              }

              _handleEventRecord(
                payload.newRecord,
                expectedSchoolId: schoolId,
                isSuper: isSuper,
                isCreate: payload.eventType == PostgresChangeEvent.insert,
              );
            },
          )
          .subscribe((status, [error]) {
            if (status == RealtimeSubscribeStatus.channelError ||
                status == RealtimeSubscribeStatus.timedOut) {
              debugPrint('PostgresChanges channel $status ($error)');
            }
          });
      _postgresChannel = pChannel;

      // Safety fallback sync if browser background-throttles WebSocket frames
      _syncTimer = Timer.periodic(
        const Duration(seconds: 20),
        (_) => unawaited(_pollPendingChanges(notifyNew: true)),
      );
    } catch (e) {
      debugPrint('AdminPasswordResetRealtimeBridge error: $e');
    }
  }

  void _handleEventRecord(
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
    final status = (rec['status']?.toString() ?? '').toLowerCase();

    if (id != null && id.isNotEmpty) {
      if (status == 'pending' && _knownPendingIds.add(id)) {
        // Optimistic immediate badge bump + instant pill notification on exact arrival frame
        ref
            .read(livePendingResetCountProvider.notifier)
            .setCount(_knownPendingIds.length);
        final studentName = (rec['full_name']?.toString() ?? '').trim();
        final email = (rec['email']?.toString() ?? '').trim();
        final label = studentName.isNotEmpty
            ? studentName
            : (email.isNotEmpty ? email : 'un élève');
        _showLiveNotification(label);
      } else if (status != 'pending' && _knownPendingIds.remove(id)) {
        ref
            .read(livePendingResetCountProvider.notifier)
            .setCount(_knownPendingIds.length);
      } else if (isCreate && status == 'pending') {
        ref
            .read(livePendingResetCountProvider.notifier)
            .setCount(_knownPendingIds.length);
      }
    }

    ref.invalidate(pendingPasswordResetCountProvider);
    ref.invalidate(passwordResetRequestsProvider);

    if (status == 'completed') {
      ref.invalidate(usersProvider);
    }
  }

  Future<void> _pollPendingChanges({required bool notifyNew}) async {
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
          .from('password_reset_requests')
          .select('id, full_name, email')
          .eq('status', 'pending');
      if (!isSuper && schoolId != null) {
        query = query.eq('school_id', schoolId);
      }
      final rows = (await query) as List;
      if (!mounted) return;

      final currentIds = <String>{};
      final newlyArrived = <Map<String, dynamic>>[];

      for (final raw in rows) {
        if (raw is! Map) continue;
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
            .read(livePendingResetCountProvider.notifier)
            .setCount(_knownPendingIds.length);
        ref.invalidate(pendingPasswordResetCountProvider);
        ref.invalidate(passwordResetRequestsProvider);
      }

      if (newlyArrived.isNotEmpty) {
        final first = newlyArrived.first;
        final name = (first['full_name']?.toString() ?? '').trim();
        final email = (first['email']?.toString() ?? '').trim();
        final label = newlyArrived.length > 1
            ? '${newlyArrived.length} nouvelles demandes'
            : (name.isNotEmpty
                ? name
                : (email.isNotEmpty ? email : 'un élève'));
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
      message: 'Nouvelle demande de réinitialisation : $label',
      type: FeedbackPillType.info,
      duration: const Duration(seconds: 6),
      actionLabel: 'Voir',
      overlayState: overlay,
      onAction: () => ref.read(routerProvider).go('/password-resets'),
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
