import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/localization/console_translations.dart';
import '../../core/theme/console_theme.dart';
import 'console_school_team_panel.dart';

/// Multi-tenant live Admin Dashboard devices, login & inactivity history, exact
/// desktop names, and instant per-device / per-school logout controls for
/// Console Settings.
class ConsoleAdminSessionsPanel extends StatefulWidget {
  final List<Map<String, dynamic>> schools;
  final ConsoleLanguage language;
  final List<Map<String, dynamic>>? initialSessions;

  const ConsoleAdminSessionsPanel({
    super.key,
    required this.schools,
    required this.language,
    this.initialSessions,
  });

  @override
  State<ConsoleAdminSessionsPanel> createState() =>
      _ConsoleAdminSessionsPanelState();
}

class _ConsoleAdminSessionsPanelState extends State<ConsoleAdminSessionsPanel> {
  List<Map<String, dynamic>> _sessions = [];
  bool _isLoading = true;
  bool _isWorking = false;
  String _statusFilter = 'all'; // 'all', 'live', 'inactive', 'history'
  String? _selectedSchoolId;
  String _searchQuery = '';
  final Set<String> _expandedSchoolIds = {};
  final TextEditingController _searchCtrl = TextEditingController();
  RealtimeChannel? _channel;
  Timer? _debounce;
  Timer? _clockTicker;

  bool get _isFr => widget.language == ConsoleLanguage.fr;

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
      for (final s in _sessions) {
        if (_effectiveStatus(s) == 'active' || _effectiveStatus(s) == 'idle') {
          _expandedSchoolIds.add(s['school_id']?.toString() ?? '__platform__');
        }
      }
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
  void dispose() {
    _searchCtrl.dispose();
    _debounce?.cancel();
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
        .channel('console_admin_sessions_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'admin_sessions',
          callback: (_) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 250), () {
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
        params: {'p_school_id': null, 'p_limit': 500},
      );
      if (res is Map && res['sessions'] is List && mounted) {
        final list = (res['sessions'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        setState(() {
          _sessions = list;
          _isLoading = false;
          if (_expandedSchoolIds.isEmpty) {
            for (final s in list) {
              if (_effectiveStatus(s) == 'active' ||
                  _effectiveStatus(s) == 'idle') {
                final sid = s['school_id']?.toString() ?? '__platform__';
                _expandedSchoolIds.add(sid);
              }
            }
          }
        });
        return;
      }
    } catch (e) {
      debugPrint('ConsoleAdminSessionsPanel load error: $e');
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

  bool _matchesFilter(Map<String, dynamic> s) {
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

    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    final fields = [
      s['school_name'],
      s['school_code'],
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
  }

  String _formatDateTime(dynamic raw) {
    if (raw == null) return '-';
    final dt = DateTime.tryParse(raw.toString())?.toLocal();
    if (dt == null) return '-';
    return DateFormat('dd/MM/yyyy HH:mm:ss').format(dt);
  }

  String _relativeTime(dynamic raw) {
    if (raw == null) return '';
    final dt = DateTime.tryParse(raw.toString())?.toLocal();
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 45) return _isFr ? 'à l\'instant' : 'just now';
    if (diff.inMinutes < 60) {
      return _isFr ? 'il y a ${diff.inMinutes} min' : '${diff.inMinutes}m ago';
    }
    if (diff.inHours < 24) {
      return _isFr ? 'il y a ${diff.inHours} h' : '${diff.inHours}h ago';
    }
    return _isFr ? 'il y a ${diff.inDays} j' : '${diff.inDays}d ago';
  }

  Future<void> _confirmRevokeSession(Map<String, dynamic> s) async {
    final sessionId = s['id']?.toString() ?? '';
    if (sessionId.isEmpty) return;
    final desktopName = (s['desktop_name'] ?? s['device_label'] ?? 'Device')
        .toString();
    final userName = (s['user_full_name'] ?? s['user_email'] ?? 'Admin')
        .toString();
    final schoolName = (s['school_name'] ?? '').toString();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          _isFr ? 'Déconnecter cet appareil ?' : 'Force logout this device?',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          _isFr
              ? 'La session de "$userName" ($schoolName) sur le poste "$desktopName" sera immédiatement révoquée.'
              : 'The session for "$userName" ($schoolName) on "$desktopName" will be terminated immediately.',
          style: const TextStyle(
            fontSize: 13.5,
            color: ConsoleColors.textSecondary,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_isFr ? 'Annuler' : 'Cancel'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.logout_rounded, size: 16),
            label: Text(_isFr ? 'Déconnecter' : 'Force Logout'),
            style: ElevatedButton.styleFrom(
              backgroundColor: ConsoleColors.error,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _runRevoke(sessionId: sessionId, label: desktopName);
  }

  Future<void> _confirmRevokeSchool(
    String schoolId,
    String schoolName,
    int activeCount,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          _isFr
              ? 'Déconnecter toute l\'école ?'
              : 'Disconnect all school devices?',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          _isFr
              ? '$activeCount appareil(s) connecté(s) de "$schoolName" seront immédiatement déconnectés.'
              : '$activeCount active/idle session(s) for "$schoolName" will be signed out immediately.',
          style: const TextStyle(
            fontSize: 13.5,
            color: ConsoleColors.textSecondary,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_isFr ? 'Annuler' : 'Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: ConsoleColors.error,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            child: Text(_isFr ? 'Tout déconnecter' : 'Disconnect All'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _runRevoke(schoolId: schoolId, label: schoolName);
  }

  Future<void> _runRevoke({
    String? sessionId,
    String? schoolId,
    required String label,
  }) async {
    final prev = _sessions.map((e) => Map<String, dynamic>.from(e)).toList();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    setState(() {
      _isWorking = true;
      _sessions = _sessions.map((s) {
        final match = (sessionId != null && s['id']?.toString() == sessionId) ||
            (sessionId == null &&
                schoolId != null &&
                s['school_id']?.toString() == schoolId &&
                s['status'] != 'logged_out' &&
                s['status'] != 'revoked');
        if (!match) return s;
        return {
          ...s,
          'status': 'revoked',
          'is_revoked': true,
          'revoked_at': nowIso,
          'inactive_at': s['inactive_at'] ?? nowIso,
          'revocation_reason': 'Déconnecté à distance depuis SaaS Console',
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
          'p_reason': 'Déconnecté à distance depuis la console SaaS',
        },
      );
      if (mounted) {
        setState(() => _isWorking = false);
        final count = (res is Map ? res['revoked_count'] : null) ?? 1;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _isFr
                  ? 'Déconnexion immédiate effectuée ($label • $count session(s)).'
                  : 'Instant logout sent ($label • $count session(s)).',
            ),
            backgroundColor: ConsoleColors.success,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      unawaited(_loadSessions(silent: true));
    } catch (e) {
      if (mounted) {
        setState(() {
          _sessions = prev;
          _isWorking = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: ConsoleColors.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final liveTotal = _sessions.where((s) => _effectiveStatus(s) == 'active').length;
    final idleTotal = _sessions.where((s) {
      final st = _effectiveStatus(s);
      return st == 'idle' || st == 'inactive';
    }).length;
    final onlineSchoolIds = _sessions
        .where((s) => _effectiveStatus(s) == 'active')
        .map((s) => s['school_id']?.toString())
        .whereType<String>()
        .toSet();

    // Build unified school list (all schools from PlatformState + any platform sessions)
    final schoolMetaMap = <String, Map<String, dynamic>>{};
    for (final sch in widget.schools) {
      final id = sch['id']?.toString() ?? '';
      if (id.isNotEmpty) {
        schoolMetaMap[id] = sch;
      }
    }

    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final id in schoolMetaMap.keys) {
      if (_selectedSchoolId == null || _selectedSchoolId == id) {
        grouped[id] = [];
      }
    }

    for (final s in _sessions) {
      final sid = s['school_id']?.toString() ?? '__platform__';
      if (_selectedSchoolId != null && _selectedSchoolId != sid) continue;
      if (!schoolMetaMap.containsKey(sid) && sid != '__platform__') {
        schoolMetaMap[sid] = {
          'id': sid,
          'name': s['school_name'] ?? 'École',
          'code': s['school_code'] ?? '',
          'is_active': s['school_is_active'] ?? true,
        };
      }
      grouped.putIfAbsent(sid, () => []);
      if (_matchesFilter(s)) {
        grouped[sid]!.add(s);
      }
    }

    final schoolEntries = grouped.entries.where((entry) {
      if (_selectedSchoolId != null) return entry.key == _selectedSchoolId;
      if (_searchQuery.trim().isNotEmpty || _statusFilter != 'all') {
        final meta = schoolMetaMap[entry.key];
        final schMatch = _searchQuery.trim().isNotEmpty &&
            meta != null &&
            ((meta['name']?.toString().toLowerCase().contains(_searchQuery.trim().toLowerCase()) ?? false) ||
                (meta['code']?.toString().toLowerCase().contains(_searchQuery.trim().toLowerCase()) ?? false));
        return entry.value.isNotEmpty || (_statusFilter == 'all' && schMatch);
      }
      return entry.key != '__platform__' || entry.value.isNotEmpty;
    }).toList();

    schoolEntries.sort((a, b) {
      final aLive = a.value.where((s) => _effectiveStatus(s) == 'active').length;
      final bLive = b.value.where((s) => _effectiveStatus(s) == 'active').length;
      if (aLive != bLive) return bLive.compareTo(aLive);
      if (a.value.length != b.value.length) {
        return b.value.length.compareTo(a.value.length);
      }
      final aName = schoolMetaMap[a.key]?['name']?.toString() ?? 'Plateforme';
      final bName = schoolMetaMap[b.key]?['name']?.toString() ?? 'Plateforme';
      return aName.compareTo(bName);
    });

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: ConsoleColors.cardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top header
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: ConsoleColors.brandSoft,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.devices_other_rounded,
                  color: ConsoleColors.brand,
                  size: 21,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _isFr
                          ? 'Appareils connectés & Historique des connexions par école'
                          : 'Live Admin Devices & Login History per School',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: ConsoleColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _isFr
                          ? 'Liste en temps réel de chaque école : poste exact (nom Desktop), heure d\'inactivité, historique et déconnexion instantanée'
                          : 'Live connected admin dashboards per school with exact desktop name, inactivity timestamps, history, and instant force-logout',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: ConsoleColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: _isFr ? 'Actualiser' : 'Refresh',
                onPressed: _isWorking ? null : () => _loadSessions(),
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Summary KPI strip
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              _kpiBadge(
                icon: Icons.circle,
                color: ConsoleColors.success,
                bg: const Color(0xFFECFDF5),
                label: _isFr
                    ? '$liveTotal appareil(s) en ligne'
                    : '$liveTotal live device(s)',
              ),
              _kpiBadge(
                icon: Icons.pause_circle_filled_rounded,
                color: const Color(0xFFD97706),
                bg: const Color(0xFFFEF3C7),
                label: _isFr
                    ? '$idleTotal inactif(s)'
                    : '$idleTotal inactive/idle',
              ),
              _kpiBadge(
                icon: Icons.school_rounded,
                color: ConsoleColors.brand,
                bg: ConsoleColors.brandSoft,
                label: _isFr
                    ? '${onlineSchoolIds.length}/${widget.schools.length} école(s) active(s)'
                    : '${onlineSchoolIds.length}/${widget.schools.length} school(s) online',
              ),
              _kpiBadge(
                icon: Icons.history_rounded,
                color: ConsoleColors.textSecondary,
                bg: const Color(0xFFF1F5F9),
                label: _isFr
                    ? '${_sessions.length} connexion(s) enregistrée(s)'
                    : '${_sessions.length} recorded login(s)',
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Filter & Search bar
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _filterChip('all', _isFr ? 'Tous' : 'All'),
                  _filterChip('live', _isFr ? 'En ligne' : 'Live'),
                  _filterChip('inactive', _isFr ? 'Inactifs' : 'Inactive'),
                  _filterChip('history', _isFr ? 'Historique' : 'History'),
                ],
              ),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: ConsoleColors.cardBorder),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String?>(
                        value: _selectedSchoolId,
                        hint: Text(
                          _isFr ? 'Toutes les écoles' : 'All schools',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: ConsoleColors.textPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                        items: [
                          DropdownMenuItem<String?>(
                            value: null,
                            child: Text(_isFr ? 'Toutes les écoles' : 'All schools'),
                          ),
                          ...widget.schools.map((sch) {
                            final id = sch['id']?.toString() ?? '';
                            return DropdownMenuItem<String?>(
                              value: id,
                              child: Text(sch['name']?.toString() ?? id),
                            );
                          }),
                        ],
                        onChanged: (v) => setState(() {
                          _selectedSchoolId = v;
                          if (v != null) _expandedSchoolIds.add(v);
                        }),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 260,
                    height: 38,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (v) => setState(() => _searchQuery = v),
                      style: const TextStyle(fontSize: 12.5),
                      decoration: InputDecoration(
                        hintText: _isFr
                            ? 'École, admin, nom PC, IP...'
                            : 'School, admin, PC name, IP...',
                        hintStyle: const TextStyle(
                          fontSize: 12,
                          color: ConsoleColors.textSecondary,
                        ),
                        prefixIcon: const Icon(Icons.search_rounded, size: 16),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 0,
                        ),
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(
                            color: ConsoleColors.cardBorder,
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(
                            color: ConsoleColors.cardBorder,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 18),

          if (_isLoading && _sessions.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (schoolEntries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: Text(
                  _isFr
                      ? 'Aucune école ou connexion trouvée.'
                      : 'No matching schools or sessions found.',
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: ConsoleColors.textSecondary,
                  ),
                ),
              ),
            )
          else
            ...schoolEntries.map((entry) {
              final sid = entry.key;
              final meta = schoolMetaMap[sid];
              final schoolName =
                  meta?['name']?.toString() ?? (_isFr ? 'Plateforme SaaS' : 'Platform');
              final schoolCode = meta?['code']?.toString() ?? '';
              final rows = entry.value;
              final liveInSchool = rows
                  .where((r) => _effectiveStatus(r) == 'active')
                  .length;
              final idleInSchool = rows.where((r) {
                final st = _effectiveStatus(r);
                return st == 'idle' || st == 'inactive';
              }).length;
              final controllableCount = rows.where((r) {
                final st = _effectiveStatus(r);
                return st == 'active' || st == 'idle' || st == 'inactive';
              }).length;
              final isExpanded = _expandedSchoolIds.contains(sid) ||
                  _selectedSchoolId == sid ||
                  _searchQuery.trim().isNotEmpty;

              return Container(
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: const Color(0xFFFAFBFD),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: liveInSchool > 0
                        ? const Color(0xFFA7F3D0)
                        : ConsoleColors.cardBorder,
                  ),
                ),
                child: Column(
                  children: [
                    InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => setState(() {
                        if (_expandedSchoolIds.contains(sid)) {
                          _expandedSchoolIds.remove(sid);
                        } else {
                          _expandedSchoolIds.add(sid);
                        }
                      }),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                gradient: ConsoleColors.primaryGradient,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Center(
                                child: Text(
                                  schoolName.isNotEmpty
                                      ? schoolName[0].toUpperCase()
                                      : 'E',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 15,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        schoolName,
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: ConsoleColors.textPrimary,
                                        ),
                                      ),
                                      if (schoolCode.isNotEmpty)
                                        Text(
                                          '($schoolCode)',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: ConsoleColors.textSecondary,
                                          ),
                                        ),
                                      _miniPill(
                                        '$liveInSchool ${_isFr ? 'en ligne' : 'live'}',
                                        liveInSchool > 0
                                            ? const Color(0xFF059669)
                                            : const Color(0xFF64748B),
                                        liveInSchool > 0
                                            ? const Color(0xFFECFDF5)
                                            : const Color(0xFFE2E8F0),
                                      ),
                                      if (idleInSchool > 0)
                                        _miniPill(
                                          '$idleInSchool ${_isFr ? 'inactif' : 'idle'}',
                                          const Color(0xFFD97706),
                                          const Color(0xFFFEF3C7),
                                        ),
                                      _miniPill(
                                        '${rows.length} ${_isFr ? 'historique' : 'total'}',
                                        const Color(0xFF475569),
                                        const Color(0xFFF1F5F9),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            if (sid != '__platform__')
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: OutlinedButton.icon(
                                  onPressed: _isWorking
                                      ? null
                                      : () => showConsoleSchoolTeamModal(
                                            context: context,
                                            school: meta ??
                                                {
                                                  'id': sid,
                                                  'name': schoolName,
                                                  'code': schoolCode,
                                                },
                                            onTeamChanged: _loadSessions,
                                          ),
                                  icon: const Icon(
                                    Icons.manage_accounts_outlined,
                                    size: 14,
                                  ),
                                  label: Text(
                                    _isFr ? 'Admins & Staff' : 'Admins & Staff',
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: ConsoleColors.brand,
                                    side: BorderSide(
                                      color: ConsoleColors.brand.withValues(
                                        alpha: 0.35,
                                      ),
                                    ),
                                    backgroundColor: ConsoleColors.brandSoft,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    textStyle: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            if (controllableCount > 0 && sid != '__platform__')
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: OutlinedButton.icon(
                                  onPressed: _isWorking
                                      ? null
                                      : () => _confirmRevokeSchool(
                                            sid,
                                            schoolName,
                                            controllableCount,
                                          ),
                                  icon: const Icon(Icons.logout_rounded, size: 14),
                                  label: Text(
                                    _isFr
                                        ? 'Déconnecter l\'école'
                                        : 'Disconnect All',
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: ConsoleColors.error,
                                    side: const BorderSide(
                                      color: Color(0xFFFCA5A5),
                                    ),
                                    backgroundColor: const Color(0xFFFEF2F2),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    textStyle: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            Icon(
                              isExpanded
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              color: ConsoleColors.textSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (isExpanded) ...[
                      const Divider(height: 1, color: ConsoleColors.divider),
                      if (rows.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            _isFr
                                ? 'Aucune connexion enregistrée pour cette école.'
                                : 'No recorded logins for this school yet.',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: ConsoleColors.textSecondary,
                            ),
                          ),
                        )
                      else
                        Container(
                          color: Colors.white,
                          child: Column(
                            children: List.generate(rows.length, (idx) {
                              final row = rows[idx];
                              return Column(
                                children: [
                                  if (idx > 0)
                                    const Divider(
                                      height: 1,
                                      color: Color(0xFFF1F5F9),
                                    ),
                                  _buildSessionItem(row),
                                ],
                              );
                            }),
                          ),
                        ),
                    ],
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildSessionItem(Map<String, dynamic> s) {
    final st = _effectiveStatus(s);
    final badge = _statusBadge(st);
    final desktopName = (s['desktop_name']?.toString() ?? '').trim();
    final deviceLabel = (s['device_label']?.toString() ?? '').trim();
    final displayDevice = desktopName.isNotEmpty
        ? desktopName
        : (deviceLabel.isNotEmpty ? deviceLabel : 'Unknown Device');
    final winUser = (s['windows_user']?.toString() ?? '').trim();
    final appMode = (s['app_mode'] ?? 'web').toString();
    final osName = (s['os_name'] ?? '').toString();
    final browserName = (s['browser_name'] ?? '').toString();
    final ip = (s['ip_address'] ?? '').toString();
    final userName = (s['user_full_name']?.toString() ?? '').trim();
    final email = (s['user_email']?.toString() ?? '').trim();
    final role = (s['user_role']?.toString() ?? 'admin').toUpperCase();

    final loggedInAt = _formatDateTime(s['logged_in_at']);
    final lastSeenRel = _relativeTime(s['last_seen_at']);
    final inactiveAt = s['inactive_at'];
    final endedAt = s['revoked_at'] ?? s['logged_out_at'];
    final revokedBy = s['revoked_by_name']?.toString();
    final canRevoke = st == 'active' || st == 'idle' || st == 'inactive';

    final icon = switch (appMode) {
      'desktop_app' => Icons.desktop_windows_rounded,
      'pwa' => Icons.install_desktop_rounded,
      _ => Icons.language_rounded,
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: badge.bg,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 18, color: badge.fg),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      displayDevice,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: ConsoleColors.textPrimary,
                      ),
                    ),
                    _miniPill(badge.label, badge.fg, badge.bg),
                    _miniPill(
                      [
                        if (appMode == 'desktop_app')
                          'Talim Desktop'
                        else if (appMode == 'pwa')
                          'PWA'
                        else if (browserName.isNotEmpty)
                          browserName,
                        if (osName.isNotEmpty) osName,
                      ].join(' • '),
                      const Color(0xFF475569),
                      const Color(0xFFF1F5F9),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${userName.isNotEmpty ? userName : email} ($email) • $role'
                  '${winUser.isNotEmpty ? ' • Windows: $winUser' : ''}'
                  '${ip.isNotEmpty ? ' • IP: $ip' : ''}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: ConsoleColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  children: [
                    _stamp(
                      Icons.login_rounded,
                      '${_isFr ? 'Connecté :' : 'Logged in:'} $loggedInAt',
                      const Color(0xFF64748B),
                    ),
                    if (lastSeenRel.isNotEmpty)
                      _stamp(
                        Icons.schedule_rounded,
                        '${_isFr ? 'Vu :' : 'Last seen:'} $lastSeenRel',
                        const Color(0xFF64748B),
                      ),
                    if (inactiveAt != null)
                      _stamp(
                        Icons.pause_circle_outline_rounded,
                        '${_isFr ? 'Inactif dès :' : 'Inactive at:'} ${_formatDateTime(inactiveAt)}',
                        const Color(0xFFB45309),
                      ),
                    if (endedAt != null)
                      _stamp(
                        Icons.power_settings_new_rounded,
                        '${st == 'revoked' ? (_isFr ? 'Révoqué :' : 'Revoked:') : (_isFr ? 'Déconnecté :' : 'Logged out:')} ${_formatDateTime(endedAt)}'
                        '${revokedBy != null && revokedBy.isNotEmpty ? ' ($revokedBy)' : ''}',
                        st == 'revoked'
                            ? ConsoleColors.error
                            : const Color(0xFF64748B),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (canRevoke) ...[
            const SizedBox(width: 10),
            SizedBox(
              height: 32,
              child: OutlinedButton.icon(
                onPressed: _isWorking ? null : () => _confirmRevokeSession(s),
                icon: const Icon(Icons.logout_rounded, size: 14),
                label: Text(_isFr ? 'Déconnecter' : 'Force Logout'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: ConsoleColors.error,
                  side: const BorderSide(color: Color(0xFFFCA5A5)),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  textStyle: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _kpiBadge({
    required IconData icon,
    required Color color,
    required Color bg,
    required String label,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 7),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniPill(String text, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  Widget _stamp(IconData icon, String text, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12.5, color: color),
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
      onSelected: (_) => setState(() => _statusFilter = key),
      selectedColor: ConsoleColors.brandSoft,
      backgroundColor: const Color(0xFFF8FAFC),
      side: BorderSide(
        color: selected ? ConsoleColors.brand : ConsoleColors.cardBorder,
      ),
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        color: selected ? ConsoleColors.brand : ConsoleColors.textSecondary,
      ),
      visualDensity: VisualDensity.compact,
    );
  }

  ({String label, Color fg, Color bg}) _statusBadge(String status) {
    switch (status) {
      case 'active':
        return (
          label: _isFr ? 'En ligne' : 'Live',
          fg: const Color(0xFF059669),
          bg: const Color(0xFFECFDF5),
        );
      case 'idle':
      case 'inactive':
        return (
          label: _isFr ? 'Inactif' : 'Inactive',
          fg: const Color(0xFFD97706),
          bg: const Color(0xFFFEF3C7),
        );
      case 'revoked':
        return (
          label: _isFr ? 'Déconnecté à distance' : 'Revoked',
          fg: const Color(0xFFDC2626),
          bg: const Color(0xFFFEF2F2),
        );
      case 'logged_out':
      default:
        return (
          label: _isFr ? 'Déconnecté' : 'Logged Out',
          fg: const Color(0xFF64748B),
          bg: const Color(0xFFF1F5F9),
        );
    }
  }
}
