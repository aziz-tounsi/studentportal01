import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/services/admin_session_service.dart';
import '../../core/utils/error_messages.dart';
import '../../core/utils/pagination_helper.dart';
import 'feedback_pill.dart';
import 'skeleton_loader.dart';
import 'user_avatar.dart';

/// Displays live Admin Dashboard devices, login & inactivity history, exact
/// desktop names, and instant remote logout controls for the active school.
class AdminSessionsPanel extends StatefulWidget {
  final String schoolId;
  final String currentUserRole;
  final List<Map<String, dynamic>>? initialSessions;

  const AdminSessionsPanel({
    super.key,
    required this.schoolId,
    required this.currentUserRole,
    this.initialSessions,
  });

  @override
  State<AdminSessionsPanel> createState() => _AdminSessionsPanelState();
}

class _AdminSessionsPanelState extends State<AdminSessionsPanel> {
  static const Color _brand = Color(0xFF6D4CF6);

  List<Map<String, dynamic>> _sessions = [];
  bool _isLoading = true;
  bool _isWorking = false;
  String _statusFilter = 'all'; // 'all', 'live', 'inactive', 'history'
  String _searchQuery = '';
  int _currentPage = 1;
  int _itemsPerPage = 8;

  final TextEditingController _searchCtrl = TextEditingController();
  RealtimeChannel? _channel;
  Timer? _refreshDebounce;
  Timer? _clockTicker;

  SupabaseClient? _clientOrNull() {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialSessions != null) {
      _sessions = widget.initialSessions!
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      _isLoading = false;
    }
    if (_clientOrNull() != null) {
      _loadSessions(silent: widget.initialSessions != null);
      _subscribeRealtime();
      _clockTicker = Timer.periodic(const Duration(seconds: 25), (_) {
        if (mounted) _loadSessions(silent: true);
      });
    } else {
      _isLoading = false;
    }
  }

  @override
  void didUpdateWidget(covariant AdminSessionsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.schoolId != widget.schoolId) {
      _currentPage = 1;
      _sessions = [];
      if (_clientOrNull() != null) {
        _subscribeRealtime();
        _loadSessions();
      }
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _refreshDebounce?.cancel();
    _clockTicker?.cancel();
    try {
      _channel?.unsubscribe();
    } catch (_) {}
    super.dispose();
  }

  void _subscribeRealtime() {
    final client = _clientOrNull();
    if (client == null) return;
    try {
      _channel?.unsubscribe();
    } catch (_) {}
    _channel = client
        .channel('settings_admin_sessions_${widget.schoolId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'admin_sessions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'school_id',
            value: widget.schoolId,
          ),
          callback: (_) {
            _refreshDebounce?.cancel();
            _refreshDebounce = Timer(const Duration(milliseconds: 250), () {
              if (mounted) _loadSessions(silent: true);
            });
          },
        )
        .subscribe();
  }

  Future<void> _loadSessions({bool silent = false}) async {
    final client = _clientOrNull();
    if (client == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }
    if (!silent && mounted) {
      setState(() => _isLoading = true);
    }
    try {
      final res = await client.rpc(
        'get_admin_sessions_snapshot',
        params: {'p_school_id': widget.schoolId, 'p_limit': 250},
      );
      if (res is Map && res['sessions'] is List && mounted) {
        final list = (res['sessions'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        setState(() {
          _sessions = list;
          _isLoading = false;
        });
        return;
      }
    } catch (e) {
      debugPrint('AdminSessionsPanel load error: $e');
    }
    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  String _effectiveStatus(Map<String, dynamic> s) {
    if (s['is_revoked'] == true || s['status'] == 'revoked') return 'revoked';
    final raw = (s['status'] ?? 'active').toString();
    if (raw == 'logged_out' || raw == 'expired') return raw;
    final lastSeen = DateTime.tryParse(s['last_seen_at']?.toString() ?? '');
    if (lastSeen != null &&
        DateTime.now().toUtc().difference(lastSeen.toUtc()).inSeconds > 95) {
      return 'inactive';
    }
    return raw;
  }

  bool _isControllable(Map<String, dynamic> s) {
    final st = _effectiveStatus(s);
    if (st == 'revoked' || st == 'logged_out' || st == 'expired') return false;
    final caller = widget.currentUserRole.toLowerCase();
    final targetRole = (s['user_role']?.toString() ?? 'admin').toLowerCase();
    if (caller == 'super_admin') return true;
    if (caller == 'owner' || caller == 'admin' || caller == 'manager') {
      // School admins/owners can ONLY kick Staff accounts out; only SaaS Console kicks school admins.
      return targetRole == 'staff';
    }
    // Staff cannot kick anyone out.
    return false;
  }

  List<Map<String, dynamic>> get _filteredSessions {
    final q = _searchQuery.trim().toLowerCase();
    return _sessions.where((s) {
      final st = _effectiveStatus(s);
      if (_statusFilter == 'live' && st != 'active') return false;
      if (_statusFilter == 'inactive' && st != 'idle' && st != 'inactive') {
        return false;
      }
      if (_statusFilter == 'history' &&
          st != 'logged_out' &&
          st != 'revoked' &&
          st != 'expired' &&
          st != 'inactive') {
        return false;
      }
      if (q.isEmpty) return true;
      final fields = [
        s['user_full_name'],
        s['user_email'],
        s['desktop_name'],
        s['windows_user'],
        s['device_label'],
        s['os_name'],
        s['browser_name'],
        s['ip_address'],
      ];
      return fields.any((f) => (f?.toString() ?? '').toLowerCase().contains(q));
    }).toList();
  }

  Future<void> _confirmAndRevokeSingle(Map<String, dynamic> s) async {
    final sessionId = s['id']?.toString() ?? '';
    if (sessionId.isEmpty) return;
    final isSelf = sessionId == AdminSessionService.instance.activeSessionId;
    final desktopName = (s['desktop_name'] ?? s['device_label'] ?? 'Appareil')
        .toString();
    final userName = (s['user_full_name'] ?? s['user_email'] ?? 'Administrateur')
        .toString();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEE2E2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.phonelink_erase_rounded,
                color: Color(0xFFDC2626),
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Déconnecter cet appareil ?',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: Text(
          isSelf
              ? 'Cet appareil ($desktopName) est votre session actuelle. Vous serez immédiatement déconnecté.'
              : 'Le compte "$userName" sur le poste "$desktopName" sera immédiatement déconnecté et renvoyé vers la page de connexion.',
          style: const TextStyle(fontSize: 13.5, color: Color(0xFF475569)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.logout_rounded, size: 16),
            label: const Text('Déconnecter maintenant'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    await _executeRevoke(sessionId: sessionId, label: desktopName);
  }

  Future<void> _confirmAndRevokeOthers() async {
    final activeOthers = _sessions.where((s) {
      final st = _effectiveStatus(s);
      final id = s['id']?.toString();
      return (st == 'active' || st == 'idle' || st == 'inactive') &&
          id != null &&
          id != AdminSessionService.instance.activeSessionId &&
          _isControllable(s);
    }).length;
    if (activeOthers == 0) {
      FeedbackPill.showInfo(
        context,
        'Aucun autre appareil actif à déconnecter.',
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Déconnecter tous les autres appareils ?',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          '$activeOthers session(s) active(s) ou inactive(s) sur d\'autres postes de votre établissement seront immédiatement fermées.',
          style: const TextStyle(fontSize: 13.5, color: Color(0xFF475569)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            child: const Text('Tout déconnecter'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    await _executeRevoke(
      schoolId: widget.schoolId,
      excludeSessionId: AdminSessionService.instance.activeSessionId,
      label: '$activeOthers appareil(s)',
    );
  }

  Future<void> _executeRevoke({
    String? sessionId,
    String? schoolId,
    String? excludeSessionId,
    required String label,
  }) async {
    final prev = _sessions.map((e) => Map<String, dynamic>.from(e)).toList();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    setState(() {
      _isWorking = true;
      _sessions = _sessions.map((s) {
        final sid = s['id']?.toString();
        final match = (sessionId != null && sid == sessionId) ||
            (sessionId == null &&
                schoolId != null &&
                s['school_id']?.toString() == schoolId &&
                sid != excludeSessionId &&
                s['status'] != 'logged_out' &&
                s['status'] != 'revoked');
        if (!match) return s;
        return {
          ...s,
          'status': 'revoked',
          'is_revoked': true,
          'revoked_at': nowIso,
          'inactive_at': s['inactive_at'] ?? nowIso,
          'revocation_reason': 'Déconnecté à distance depuis Paramètres',
        };
      }).toList();
    });

    final client = _clientOrNull();
    if (client == null) {
      setState(() => _isWorking = false);
      return;
    }
    try {
      final res = await client.rpc(
        'revoke_admin_session',
        params: {
          'p_session_id': sessionId,
          'p_school_id': schoolId,
          'p_exclude_session_id': excludeSessionId,
          'p_reason': 'Déconnecté à distance par un administrateur',
        },
      );
      if (mounted) {
        setState(() => _isWorking = false);
        final count = (res is Map ? res['revoked_count'] : null) ?? 1;
        FeedbackPill.showSuccess(
          context,
          'Déconnexion immédiate envoyée ($label • $count session(s)).',
        );
      }
      unawaited(_loadSessions(silent: true));
    } catch (e) {
      if (mounted) {
        setState(() {
          _sessions = prev;
          _isWorking = false;
        });
        FeedbackPill.showError(
          context,
          UserFriendlyError.format(e, fallback: 'Impossible de déconnecter l\'appareil.'),
        );
      }
    }
  }

  String _formatDateTime(dynamic raw) {
    if (raw == null) return '-';
    final dt = DateTime.tryParse(raw.toString())?.toLocal();
    if (dt == null) return '-';
    return DateFormat('dd/MM/yyyy HH:mm:ss', 'fr_FR').format(dt);
  }

  String _relativeTime(dynamic raw) {
    if (raw == null) return '';
    final dt = DateTime.tryParse(raw.toString())?.toLocal();
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 45) return 'à l\'instant';
    if (diff.inMinutes < 60) return 'il y a ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'il y a ${diff.inHours} h';
    return 'il y a ${diff.inDays} j';
  }

  @override
  Widget build(BuildContext context) {
    final liveCount = _sessions.where((s) => _effectiveStatus(s) == 'active').length;
    final idleCount = _sessions
        .where((s) {
          final st = _effectiveStatus(s);
          return st == 'idle' || st == 'inactive';
        })
        .length;
    final historyCount = _sessions.length;

    final filtered = _filteredSessions;
    final slice = paginateItems(
      filtered,
      page: _currentPage,
      perPage: _itemsPerPage,
    );

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text(
                            'Appareils connectés & Historique des connexions',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF1E293B),
                            ),
                          ),
                          _statusSummaryPill(
                            color: const Color(0xFF10B981),
                            bg: const Color(0xFFECFDF5),
                            label: '$liveCount en ligne',
                            dot: true,
                          ),
                          if (idleCount > 0)
                            _statusSummaryPill(
                              color: const Color(0xFFD97706),
                              bg: const Color(0xFFFEF3C7),
                              label: '$idleCount inactif${idleCount > 1 ? 's' : ''}',
                            ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      const Text(
                        'Suivi en direct par poste (nom du PC, navigateur, IP, heure d\'inactivité) et déconnexion à distance instantanée',
                        style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Actualiser',
                  onPressed: _isWorking ? null : () => _loadSessions(),
                  icon: const Icon(Icons.refresh_rounded, size: 19),
                  color: const Color(0xFF475569),
                ),
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  onPressed: _isWorking ? null : _confirmAndRevokeOthers,
                  icon: const Icon(Icons.logout_rounded, size: 15),
                  label: const Text('Déconnecter les autres'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFDC2626),
                    side: const BorderSide(color: Color(0xFFFCA5A5)),
                    backgroundColor: const Color(0xFFFEF2F2),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),

          // Filter & Search bar
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _filterChip('all', 'Tous ($historyCount)'),
                    _filterChip('live', 'En ligne ($liveCount)'),
                    _filterChip('inactive', 'Inactifs ($idleCount)'),
                    _filterChip('history', 'Historique'),
                  ],
                ),
                SizedBox(
                  width: 280,
                  height: 36,
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() {
                      _searchQuery = v;
                      _currentPage = 1;
                    }),
                    style: const TextStyle(fontSize: 12.5),
                    decoration: InputDecoration(
                      hintText: 'Nom du PC, admin, email, IP...',
                      hintStyle: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF94A3B8),
                      ),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        size: 16,
                        color: Color(0xFF94A3B8),
                      ),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close_rounded, size: 15),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() {
                                  _searchQuery = '';
                                  _currentPage = 1;
                                });
                              },
                            )
                          : null,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 0,
                      ),
                      filled: true,
                      fillColor: const Color(0xFFF8FAFC),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),

          if (widget.currentUserRole.toLowerCase() == 'staff')
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(20, 14, 20, 4),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: const Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: Color(0xFFB45309),
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Rôle Staff (lecture seule) : seul un Administrateur peut déconnecter un compte Staff, et seule la Console SaaS peut déconnecter un Administrateur.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF92400E),
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // Sessions list
          if (_isLoading && _sessions.isEmpty)
            ShimmerLoading(
              child: Column(
                children: List.generate(3, (idx) {
                  return Column(
                    children: [
                      if (idx > 0)
                        const Divider(height: 1, color: Color(0xFFF1F5F9)),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 14,
                        ),
                        child: Row(
                          children: const [
                            SkeletonCircle(size: 36),
                            SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SkeletonBox(width: 160, height: 13),
                                  SizedBox(height: 6),
                                  SkeletonBox(width: 220, height: 11),
                                ],
                              ),
                            ),
                            SizedBox(width: 12),
                            SkeletonBox(width: 72, height: 24, borderRadius: 20),
                          ],
                        ),
                      ),
                    ],
                  );
                }),
              ),
            )
          else if (slice.items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20, vertical: 30),
              child: Center(
                child: Text(
                  'Aucune connexion enregistrée pour ce filtre.',
                  style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                ),
              ),
            )
          else
            ...List.generate(slice.items.length, (idx) {
              final s = slice.items[idx];
              return Column(
                children: [
                  if (idx > 0)
                    const Divider(height: 1, color: Color(0xFFF1F5F9)),
                  _buildSessionRow(s),
                ],
              );
            }),

          if (filtered.isNotEmpty)
            AdminPaginationBar(
              slice: slice,
              itemsPerPage: _itemsPerPage,
              perPageOptions: const [8, 15, 30, -1],
              onItemsPerPageChanged: (v) => setState(() {
                _itemsPerPage = v;
                _currentPage = 1;
              }),
              onPageChanged: (p) => setState(() => _currentPage = p),
            ),
        ],
      ),
    );
  }

  Widget _buildSessionRow(Map<String, dynamic> s) {
    final st = _effectiveStatus(s);
    final isSelf = s['id']?.toString() == AdminSessionService.instance.activeSessionId;
    final desktopName = (s['desktop_name']?.toString() ?? '').trim();
    final deviceLabel = (s['device_label']?.toString() ?? '').trim();
    final displayDevice = desktopName.isNotEmpty
        ? desktopName
        : (deviceLabel.isNotEmpty ? deviceLabel : 'Appareil inconnu');
    final winUser = (s['windows_user']?.toString() ?? '').trim();
    final appMode = (s['app_mode'] ?? 'web').toString();
    final osName = (s['os_name'] ?? '').toString();
    final browserName = (s['browser_name'] ?? '').toString();
    final ip = (s['ip_address'] ?? '').toString();

    final userName = (s['user_full_name']?.toString() ?? '').trim();
    final email = (s['user_email']?.toString() ?? '').trim();
    final role = (s['user_role']?.toString() ?? 'admin').toLowerCase();

    final loggedInAt = _formatDateTime(s['logged_in_at']);
    final lastSeenRel = _relativeTime(s['last_seen_at']);
    final inactiveAt = s['inactive_at'];
    final endedAt = s['revoked_at'] ?? s['logged_out_at'];
    final revokedBy = s['revoked_by_name']?.toString();

    final badge = _statusVisuals(st);
    final canRevoke = _isControllable(s);

    final modeLabel = switch (appMode) {
      'desktop_app' => 'Talim Desktop',
      'pwa' => 'Application PWA',
      _ => browserName.isNotEmpty ? browserName : 'Navigateur Web',
    };
    final modeIcon = switch (appMode) {
      'desktop_app' => Icons.desktop_windows_rounded,
      'pwa' => Icons.install_desktop_rounded,
      _ => Icons.language_rounded,
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: badge.bg,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(modeIcon, color: badge.fg, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      displayDevice,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: badge.bg,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: badge.fg,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            badge.label,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: badge.fg,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isSelf)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: _brand.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Cet appareil',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: _brand,
                          ),
                        ),
                      ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        [
                          modeLabel,
                          if (osName.isNotEmpty) osName,
                        ].join(' • '),
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF475569),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    UserAvatar(
                      name: userName.isNotEmpty ? userName : email,
                      photoUrl: s['user_photo_url']?.toString(),
                      radius: 10,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '${userName.isNotEmpty ? userName : email} ($email) • ${role.toUpperCase()}'
                        '${winUser.isNotEmpty ? ' • Session Windows: $winUser' : ''}'
                        '${ip.isNotEmpty ? ' • IP: $ip' : ''}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF475569),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  children: [
                    _metaStamp(
                      Icons.login_rounded,
                      'Connecté : $loggedInAt',
                      const Color(0xFF64748B),
                    ),
                    if (lastSeenRel.isNotEmpty)
                      _metaStamp(
                        Icons.schedule_rounded,
                        'Vu : $lastSeenRel',
                        const Color(0xFF64748B),
                      ),
                    if (inactiveAt != null)
                      _metaStamp(
                        Icons.pause_circle_outline_rounded,
                        'Inactif dès : ${_formatDateTime(inactiveAt)}',
                        const Color(0xFFB45309),
                      ),
                    if (endedAt != null)
                      _metaStamp(
                        Icons.power_settings_new_rounded,
                        '${st == 'revoked' ? 'Révoqué' : 'Déconnecté'} : ${_formatDateTime(endedAt)}'
                        '${revokedBy != null && revokedBy.isNotEmpty ? ' (par $revokedBy)' : ''}',
                        st == 'revoked'
                            ? const Color(0xFFDC2626)
                            : const Color(0xFF64748B),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (canRevoke) ...[
            const SizedBox(width: 12),
            SizedBox(
              height: 34,
              child: OutlinedButton.icon(
                onPressed: _isWorking ? null : () => _confirmAndRevokeSingle(s),
                icon: const Icon(Icons.logout_rounded, size: 14),
                label: const Text('Déconnecter'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFDC2626),
                  side: const BorderSide(color: Color(0xFFFCA5A5)),
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ] else if ((st == 'active' || st == 'idle' || st == 'inactive') &&
              (role == 'owner' || role == 'admin') &&
              widget.currentUserRole.toLowerCase() != 'staff') ...[
            const SizedBox(width: 12),
            Tooltip(
              message:
                  'Seule la Console SaaS peut déconnecter un compte Administrateur ou Propriétaire.',
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.admin_panel_settings_outlined,
                      size: 13,
                      color: Color(0xFF64748B),
                    ),
                    SizedBox(width: 5),
                    Text(
                      'Console SaaS',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _metaStamp(IconData icon, String text, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 4),
        Text(text, style: TextStyle(fontSize: 11.5, color: color)),
      ],
    );
  }

  Widget _filterChip(String key, String label) {
    final selected = _statusFilter == key;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => setState(() {
        _statusFilter = key;
        _currentPage = 1;
      }),
      selectedColor: const Color(0xFFEDE9FE),
      backgroundColor: const Color(0xFFF8FAFC),
      side: BorderSide(
        color: selected ? _brand : const Color(0xFFE2E8F0),
      ),
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        color: selected ? _brand : const Color(0xFF475569),
      ),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _statusSummaryPill({
    required Color color,
    required Color bg,
    required String label,
    bool dot = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  ({String label, Color fg, Color bg}) _statusVisuals(String status) {
    switch (status) {
      case 'active':
        return (
          label: 'En ligne',
          fg: const Color(0xFF059669),
          bg: const Color(0xFFECFDF5),
        );
      case 'idle':
      case 'inactive':
        return (
          label: 'Inactif',
          fg: const Color(0xFFD97706),
          bg: const Color(0xFFFEF3C7),
        );
      case 'revoked':
        return (
          label: 'Déconnecté à distance',
          fg: const Color(0xFFDC2626),
          bg: const Color(0xFFFEF2F2),
        );
      case 'logged_out':
      default:
        return (
          label: 'Déconnecté',
          fg: const Color(0xFF64748B),
          bg: const Color(0xFFF1F5F9),
        );
    }
  }
}
