import 'dart:math';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/theme/console_theme.dart';
import '../../data/services/user_management_service.dart';
import 'console_school_credentials_modal.dart';

/// Opens the School Admins & Staff management modal directly from any school row
/// (e.g., from ConsoleAdminSessionsPanel).
Future<void> showConsoleSchoolTeamModal({
  required BuildContext context,
  required Map<String, dynamic> school,
  VoidCallback? onTeamChanged,
}) async {
  await showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (ctx) => BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Container(
          width: 860,
          constraints: BoxConstraints(
            maxWidth: 920,
            maxHeight: MediaQuery.of(ctx).size.height * 0.88,
          ),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.16),
                blurRadius: 32,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 18,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: ConsoleColors.brandSoft,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const Icon(
                        Icons.admin_panel_settings_rounded,
                        color: ConsoleColors.brand,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Direction, Administrateurs & Staff — ${school['name'] ?? 'École'}',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: ConsoleColors.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'Seule la Console SaaS peut expulser, promouvoir, suspendre ou supprimer les Administrateurs (ainsi que le Staff).',
                            style: TextStyle(
                              fontSize: 12,
                              color: ConsoleColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: ConsoleColors.divider),
              Flexible(
                child: SingleChildScrollView(
                  child: ConsoleSchoolTeamPanel(
                    school: school,
                    onTeamChanged: onTeamChanged,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Reusable Super Admin control panel to view, create, change roles
/// (`owner` / `admin` / `staff`), suspend/activate, reset credentials, kick
/// active sessions, and delete school administrators and staff.
class ConsoleSchoolTeamPanel extends StatefulWidget {
  final Map<String, dynamic> school;
  final List<Map<String, dynamic>>? initialMembers;
  final List<Map<String, dynamic>>? initialSessions;
  final VoidCallback? onTeamChanged;

  const ConsoleSchoolTeamPanel({
    super.key,
    required this.school,
    this.initialMembers,
    this.initialSessions,
    this.onTeamChanged,
  });

  @override
  State<ConsoleSchoolTeamPanel> createState() => _ConsoleSchoolTeamPanelState();
}

class _ConsoleSchoolTeamPanelState extends State<ConsoleSchoolTeamPanel> {
  bool _isLoading = true;
  bool _isWorking = false;
  List<Map<String, dynamic>> _members = [];
  Map<String, List<Map<String, dynamic>>> _liveSessionsByUser = {};
  final Set<String> _unhiddenIds = {};
  String _roleFilter = 'all'; // 'all' | 'admin' | 'staff'

  String get _schoolId => widget.school['id']?.toString() ?? '';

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
    if (widget.initialMembers != null) {
      _members = widget.initialMembers!
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      _groupSessions(widget.initialSessions ?? const []);
      _isLoading = false;
    } else {
      _loadData();
    }
  }

  void _groupSessions(List<Map<String, dynamic>> sessions) {
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final s in sessions) {
      if (s['is_revoked'] == true || s['status'] == 'revoked') continue;
      final raw = (s['status'] ?? 'active').toString();
      if (raw == 'logged_out' || raw == 'expired') continue;
      final uid = s['user_id']?.toString() ?? '';
      if (uid.isEmpty) continue;
      grouped.putIfAbsent(uid, () => []).add(s);
    }
    _liveSessionsByUser = grouped;
  }

  Future<void> _loadData({bool silent = false}) async {
    final client = _clientOrNull();
    if (client == null || _schoolId.isEmpty) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }
    if (!silent && mounted) setState(() => _isLoading = true);
    try {
      final membersFuture = UserManagementService.getSchoolTeamMembers(_schoolId);
      final sessionsFuture = client.rpc(
        'get_admin_sessions_snapshot',
        params: {'p_school_id': _schoolId, 'p_limit': 200},
      );
      final results = await Future.wait<dynamic>([
        membersFuture,
        sessionsFuture,
      ]);
      if (!mounted) return;
      final members = results[0] as List<Map<String, dynamic>>;
      final snap = results[1];
      final sessions = (snap is Map && snap['sessions'] is List)
          ? (snap['sessions'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];

      setState(() {
        _members = members;
        _groupSessions(sessions);
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('ConsoleSchoolTeamPanel load error: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _kickUserSessions(Map<String, dynamic> member) async {
    final uid = member['id']?.toString() ?? '';
    final name = (member['full_name'] ?? member['email'] ?? 'Membre').toString();
    final sessions = _liveSessionsByUser[uid] ?? const [];
    if (uid.isEmpty || sessions.isEmpty) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Expulser / Déconnecter ce compte ?',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          '${sessions.length} appareil(s) connecté(s) pour "$name" seront déconnectés instantanément.',
          style: const TextStyle(fontSize: 13.5, color: ConsoleColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.logout_rounded, size: 15),
            label: const Text('Déconnecter maintenant'),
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

    setState(() => _isWorking = true);
    try {
      final count = await UserManagementService.revokeUserSessions(userId: uid);
      if (mounted) {
        setState(() {
          _liveSessionsByUser.remove(uid);
          _isWorking = false;
        });
        widget.onTeamChanged?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              count > 0
                  ? '$count session(s) de "$name" déconnectée(s).'
                  : 'Sessions révoquées.',
            ),
            backgroundColor: ConsoleColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isWorking = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erreur lors de la déconnexion : $e'),
            backgroundColor: ConsoleColors.error,
          ),
        );
      }
    }
  }

  Future<void> _changeRole(Map<String, dynamic> member, String newRole) async {
    final uid = member['id']?.toString() ?? '';
    final oldRole = (member['role'] ?? 'admin').toString().toLowerCase();
    if (uid.isEmpty || newRole == oldRole) return;

    setState(() => _isWorking = true);
    final res = await UserManagementService.updateUser(
      userId: uid,
      role: newRole,
    );
    if (!mounted) return;
    setState(() => _isWorking = false);

    if (res['success'] == true) {
      setState(() {
        final idx = _members.indexWhere((m) => m['id']?.toString() == uid);
        if (idx >= 0) {
          _members[idx] = Map<String, dynamic>.from(_members[idx])
            ..['role'] = newRole;
        }
      });
      widget.onTeamChanged?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Rôle mis à jour vers ${_roleLabel(newRole)}.'),
          backgroundColor: ConsoleColors.success,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['error']?.toString() ?? 'Erreur de mise à jour.'),
          backgroundColor: ConsoleColors.error,
        ),
      );
    }
  }

  Future<void> _toggleActive(Map<String, dynamic> member) async {
    final uid = member['id']?.toString() ?? '';
    final currentlyActive = member['is_active'] == true;
    final nextActive = !currentlyActive;
    final name = (member['full_name'] ?? member['email'] ?? '').toString();

    setState(() => _isWorking = true);
    final res = await UserManagementService.toggleUserActive(
      userId: uid,
      isActive: nextActive,
    );
    if (!mounted) return;
    setState(() => _isWorking = false);

    if (res['success'] == true) {
      setState(() {
        final idx = _members.indexWhere((m) => m['id']?.toString() == uid);
        if (idx >= 0) {
          _members[idx] = Map<String, dynamic>.from(_members[idx])
            ..['is_active'] = nextActive;
        }
        if (!nextActive) {
          _liveSessionsByUser.remove(uid);
        }
      });
      widget.onTeamChanged?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            nextActive
                ? 'Compte "$name" réactivé.'
                : 'Compte "$name" suspendu et déconnecté.',
          ),
          backgroundColor: ConsoleColors.success,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['error']?.toString() ?? 'Erreur lors du changement de statut.'),
          backgroundColor: ConsoleColors.error,
        ),
      );
    }
  }

  Future<void> _deleteMember(Map<String, dynamic> member) async {
    final uid = member['id']?.toString() ?? '';
    final name = (member['full_name'] ?? member['email'] ?? '').toString();
    final roleLabel = _roleLabel((member['role'] ?? 'admin').toString());
    if (uid.isEmpty) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Supprimer ce compte $roleLabel ?',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'Le compte "$name" ($roleLabel) sera définitivement supprimé et immédiatement déconnecté de tous les appareils.',
          style: const TextStyle(fontSize: 13.5, color: ConsoleColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: ConsoleColors.error,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _isWorking = true);
    final res = await UserManagementService.deleteUser(uid);
    if (!mounted) return;
    setState(() => _isWorking = false);

    if (res['success'] == true) {
      setState(() {
        _members.removeWhere((m) => m['id']?.toString() == uid);
        _liveSessionsByUser.remove(uid);
      });
      widget.onTeamChanged?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Compte "$name" supprimé et déconnecté.'),
          backgroundColor: ConsoleColors.success,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['error']?.toString() ?? 'Suppression impossible.'),
          backgroundColor: ConsoleColors.error,
        ),
      );
    }
  }

  Future<void> _showCreateMemberDialog() async {
    final created = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (ctx) => _ConsoleAddTeamMemberDialog(schoolId: _schoolId),
    );
    if (created == true && mounted) {
      await _loadData();
      widget.onTeamChanged?.call();
    }
  }

  String _roleLabel(String role) {
    switch (role.toLowerCase()) {
      case 'owner':
        return 'Propriétaire / Directeur';
      case 'admin':
        return 'Administrateur';
      case 'staff':
        return 'Staff';
      default:
        return role;
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _members.where((m) {
      final r = (m['role'] ?? '').toString().toLowerCase();
      if (_roleFilter == 'admin') return r == 'owner' || r == 'admin';
      if (_roleFilter == 'staff') return r == 'staff';
      return true;
    }).toList();

    final adminCount = _members.where((m) {
      final r = (m['role'] ?? '').toString().toLowerCase();
      return r == 'owner' || r == 'admin';
    }).length;
    final staffCount = _members
        .where((m) => (m['role'] ?? '').toString().toLowerCase() == 'staff')
        .length;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _filterChip('all', 'Tous (${_members.length})'),
                  _filterChip('admin', 'Administrateurs ($adminCount)'),
                  _filterChip('staff', 'Staff ($staffCount)'),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Actualiser',
                    onPressed: _isWorking ? null : () => _loadData(),
                    icon: const Icon(Icons.refresh_rounded, size: 19),
                  ),
                  const SizedBox(width: 6),
                  ElevatedButton.icon(
                    onPressed: _isWorking ? null : _showCreateMemberDialog,
                    icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
                    label: const Text('Ajouter Admin / Staff'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ConsoleColors.brand,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (filtered.isEmpty)
            Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: ConsoleColors.cardBorder),
              ),
              child: const Center(
                child: Text(
                  'Aucun compte Administrateur ou Staff trouvé pour ce filtre.',
                  style: TextStyle(
                    fontSize: 13,
                    color: ConsoleColors.textSecondary,
                  ),
                ),
              ),
            )
          else
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: ConsoleColors.cardBorder),
              ),
              child: Column(
                children: List.generate(filtered.length, (i) {
                  final m = filtered[i];
                  return Column(
                    children: [
                      if (i > 0)
                        const Divider(height: 1, color: ConsoleColors.divider),
                      _buildMemberRow(m),
                    ],
                  );
                }),
              ),
            ),
        ],
      ),
    );
  }

  Widget _filterChip(String key, String label) {
    final active = _roleFilter == key;
    return ChoiceChip(
      selected: active,
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: active ? ConsoleColors.brand : ConsoleColors.textSecondary,
        ),
      ),
      selectedColor: ConsoleColors.brandSoft,
      backgroundColor: const Color(0xFFF8FAFC),
      side: BorderSide(
        color: active ? ConsoleColors.brand : ConsoleColors.cardBorder,
      ),
      onSelected: (_) => setState(() => _roleFilter = key),
    );
  }

  Widget _buildMemberRow(Map<String, dynamic> m) {
    final uid = m['id']?.toString() ?? '';
    final name = (m['full_name'] ?? 'Utilisateur').toString();
    final email = (m['email'] ?? '—').toString();
    final role = (m['role'] ?? 'admin').toString().toLowerCase();
    final isActive = m['is_active'] != false;
    final rawPass = (m['initial_password'] ?? '').toString().trim();
    final passVisible = _unhiddenIds.contains(uid);
    final activeSessions = _liveSessionsByUser[uid] ?? const [];
    final isOnline = activeSessions.isNotEmpty;

    final Color roleColor = role == 'owner'
        ? ConsoleColors.brand
        : (role == 'staff'
            ? const Color(0xFFD97706)
            : const Color(0xFF059669));
    final Color roleBg = role == 'owner'
        ? ConsoleColors.brandSoft
        : (role == 'staff'
            ? const Color(0xFFFFFBEB)
            : const Color(0xFFECFDF5));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: roleBg,
                child: Text(
                  name.isNotEmpty ? name[0].toUpperCase() : 'A',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: roleColor,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: ConsoleColors.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: isActive
                              ? const Color(0xFFECFDF5)
                              : const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          isActive ? 'Actif' : 'Suspendu',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: isActive
                                ? const Color(0xFF059669)
                                : const Color(0xFFDC2626),
                          ),
                        ),
                      ),
                      if (isOnline) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE0F2FE),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${activeSessions.length} connecté(s)',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0369A1),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        email,
                        style: const TextStyle(
                          fontSize: 12,
                          color: ConsoleColors.textSecondary,
                        ),
                      ),
                      if (rawPass.isNotEmpty) ...[
                        const Text(
                          ' • ',
                          style: TextStyle(color: ConsoleColors.textSecondary),
                        ),
                        Text(
                          passVisible ? rawPass : '••••••',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontFamily: 'monospace',
                            color: Color(0xFF475569),
                          ),
                        ),
                        InkWell(
                          onTap: () => setState(() {
                            if (passVisible) {
                              _unhiddenIds.remove(uid);
                            } else {
                              _unhiddenIds.add(uid);
                            }
                          }),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Icon(
                              passVisible
                                  ? Icons.visibility_off_rounded
                                  : Icons.visibility_rounded,
                              size: 14,
                              color: ConsoleColors.brand,
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: () {
                            Clipboard.setData(ClipboardData(text: rawPass));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Mot de passe copié'),
                                duration: Duration(seconds: 1),
                              ),
                            );
                          },
                          child: const Icon(
                            Icons.copy_rounded,
                            size: 13,
                            color: ConsoleColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // Role switcher dropdown (owner / admin / staff)
              Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: roleBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: roleColor.withValues(alpha: 0.25)),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: (role == 'owner' || role == 'admin' || role == 'staff')
                        ? role
                        : 'admin',
                    borderRadius: BorderRadius.circular(10),
                    dropdownColor: Colors.white,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: roleColor,
                    ),
                    icon: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: roleColor,
                    ),
                    items: const [
                      DropdownMenuItem(value: 'owner', child: Text('Directeur')),
                      DropdownMenuItem(value: 'admin', child: Text('Administrateur')),
                      DropdownMenuItem(value: 'staff', child: Text('Staff')),
                    ],
                    onChanged: _isWorking
                        ? null
                        : (v) {
                            if (v != null && v != role) _changeRole(m, v);
                          },
                  ),
                ),
              ),
              if (isOnline)
                OutlinedButton.icon(
                  onPressed: _isWorking ? null : () => _kickUserSessions(m),
                  icon: const Icon(Icons.logout_rounded, size: 14),
                  label: const Text('Déconnecter'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: ConsoleColors.error,
                    side: const BorderSide(color: Color(0xFFFCA5A5)),
                    backgroundColor: const Color(0xFFFEF2F2),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: _isWorking
                    ? null
                    : () => showConsoleSchoolCredentialsModal(
                          context: context,
                          school: widget.school,
                          preselectedUser: m,
                          onPasswordChanged: () {
                            _loadData();
                            widget.onTeamChanged?.call();
                          },
                        ),
                icon: const Icon(Icons.key_rounded, size: 14),
                label: const Text('Accès'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: ConsoleColors.brand,
                  side: BorderSide(
                    color: ConsoleColors.brand.withValues(alpha: 0.35),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: isActive ? 'Suspendre le compte' : 'Réactiver le compte',
                onPressed: _isWorking ? null : () => _toggleActive(m),
                icon: Icon(
                  isActive
                      ? Icons.pause_circle_outline_rounded
                      : Icons.play_circle_outline_rounded,
                  size: 19,
                  color: isActive
                      ? const Color(0xFFD97706)
                      : const Color(0xFF059669),
                ),
              ),
              IconButton(
                tooltip: 'Supprimer & déconnecter ce compte',
                onPressed: _isWorking ? null : () => _deleteMember(m),
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: 19,
                  color: ConsoleColors.error,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ConsoleAddTeamMemberDialog extends StatefulWidget {
  final String schoolId;
  const _ConsoleAddTeamMemberDialog({required this.schoolId});

  @override
  State<_ConsoleAddTeamMemberDialog> createState() =>
      _ConsoleAddTeamMemberDialogState();
}

class _ConsoleAddTeamMemberDialogState
    extends State<_ConsoleAddTeamMemberDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  late final TextEditingController _passCtrl;
  String _role = 'admin';
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _passCtrl = TextEditingController(text: _randomPass());
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  String _randomPass() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789@#!';
    final rnd = Random.secure();
    return List.generate(12, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final res = await UserManagementService.createUser(
      email: _emailCtrl.text.trim().toLowerCase(),
      password: _passCtrl.text.trim(),
      fullName: _nameCtrl.text.trim(),
      phone: _phoneCtrl.text.trim(),
      role: _role,
      schoolId: widget.schoolId,
      forcePasswordChange: true,
    );
    if (!mounted) return;
    if (res['success'] == true) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _saving = false;
        _error = res['error']?.toString() ?? 'Création impossible.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Créer un compte Direction / Admin / Staff',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: ConsoleColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 16),
                if (_error != null) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: ConsoleColors.error,
                      ),
                    ),
                  ),
                ],
                TextFormField(
                  controller: _nameCtrl,
                  decoration: InputDecoration(
                    labelText: 'Nom complet',
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? 'Requis' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: InputDecoration(
                    labelText: 'Adresse e-mail',
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  validator: (v) => v == null || !v.contains('@')
                      ? 'Email invalide'
                      : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: _role,
                  decoration: InputDecoration(
                    labelText: 'Rôle',
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  borderRadius: BorderRadius.circular(12),
                  dropdownColor: Colors.white,
                  items: const [
                    DropdownMenuItem(value: 'owner', child: Text('Propriétaire / Directeur')),
                    DropdownMenuItem(value: 'admin', child: Text('Administrateur')),
                    DropdownMenuItem(value: 'staff', child: Text('Staff / Secrétariat')),
                  ],
                  onChanged: _saving
                      ? null
                      : (v) {
                          if (v != null) setState(() => _role = v);
                        },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _passCtrl,
                  style: const TextStyle(fontFamily: 'monospace'),
                  decoration: InputDecoration(
                    labelText: 'Mot de passe temporaire',
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    suffixIcon: IconButton(
                      onPressed: () =>
                          setState(() => _passCtrl.text = _randomPass()),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                    ),
                  ),
                  validator: (v) =>
                      v == null || v.trim().length < 6 ? 'Min 6 caractères' : null,
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      onPressed:
                          _saving ? null : () => Navigator.pop(context, false),
                      child: const Text('Annuler'),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton(
                      onPressed: _saving ? null : _submit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: ConsoleColors.brand,
                        foregroundColor: Colors.white,
                      ),
                      child: Text(_saving ? 'Création...' : 'Créer le compte'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
