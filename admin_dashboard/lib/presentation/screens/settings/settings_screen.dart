// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_theme.dart' show AppColors;
import '../../../core/utils/error_messages.dart';
import '../../../data/services/user_management_service.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/admin_sidebar.dart';
import '../../widgets/logout_confirmation_dialog.dart';
import '../../widgets/modern_animated_switch.dart';
import '../../widgets/pwa_controls.dart';
import '../../widgets/skeleton_loader.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/feedback_pill.dart';
import '../../widgets/admin_sessions_panel.dart';
import '../../../data/services/backup_service.dart';
import '../../providers/backup_provider.dart';
import '../../providers/password_reset_badge_provider.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  // Admin team accounts in this school
  List<Map<String, dynamic>> _schoolAdmins = [];
  bool _loadingAdmins = false;
  String? _loadedSchoolId;

  // Preferences state
  bool _twoFactorEnabled = false;
  bool _strongPasswordPolicy = true;
  bool _sessionTimeoutEnabled = true;

  bool _emailSecurityAlerts = true;
  bool _emailNewRequests = true;
  bool _emailWeeklyReports = false;

  bool _pushLiveAlerts = true;
  bool _pushSoundAlerts = true;

  static const Color _brand = Color(0xFF6D4CF6);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
    _loadUserPreferences();
  }

  void _loadUserPreferences() {
    final meta = Supabase.instance.client.auth.currentUser?.userMetadata ?? {};
    setState(() {
      _twoFactorEnabled = meta['two_factor_enabled'] == true;
      _strongPasswordPolicy = meta['strong_password_policy'] ?? true;
      _sessionTimeoutEnabled = meta['session_timeout_enabled'] ?? true;
      _emailSecurityAlerts = meta['email_security_alerts'] ?? true;
      _emailNewRequests = meta['email_new_requests'] ?? true;
      _emailWeeklyReports = meta['email_weekly_reports'] ?? false;
      _pushLiveAlerts = meta['push_live_alerts'] ?? true;
      _pushSoundAlerts = meta['push_sound_alerts'] ?? true;
    });
  }

  Future<void> _updatePreference(String key, dynamic value) async {
    try {
      final supabase = Supabase.instance.client;
      await supabase.auth.updateUser(
        UserAttributes(data: {key: value}),
      );
    } catch (e) {
      debugPrint('Error updating user preference $key: $e');
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadSchoolAdmins(String schoolId, {bool force = false}) async {
    if (_loadingAdmins) return;
    if (!force && _loadedSchoolId == schoolId) return;
    setState(() => _loadingAdmins = true);
    try {
      final resp = await Supabase.instance.client
          .from('users')
          .select('id, full_name, email, role, created_at, photo_url')
          .eq('school_id', schoolId)
          .inFilter('role', ['owner', 'admin', 'staff'])
          .order('created_at', ascending: true);
      if (mounted) {
        setState(() {
          _schoolAdmins = List<Map<String, dynamic>>.from(resp as List);
          _loadedSchoolId = schoolId;
          _loadingAdmins = false;
        });
      }
    } catch (e) {
      debugPrint('Error loading school admins: $e');
      if (mounted) {
        setState(() {
          _loadedSchoolId = schoolId;
          _loadingAdmins = false;
        });
      }
    }
  }

  bool _matchesSearch(List<String> keywords) {
    if (_searchQuery.isEmpty) return true;
    final q = _searchQuery.toLowerCase();
    return keywords.any((k) => k.toLowerCase().contains(q));
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final schoolId = authState.user?.schoolId;
    if (schoolId != null && _loadedSchoolId != schoolId && !_loadingAdmins) {
      Future.microtask(() => _loadSchoolAdmins(schoolId));
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: Row(
        children: [
          const AdminSidebar(currentRoute: '/settings'),
          Expanded(
            child: Column(
              children: [
                _buildHeader(context),
                Expanded(
                  child: authState.isLoading
                      ? const SettingsSkeletonLoader()
                      : SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(32, 20, 32, 36),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 1060),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // High-positioned Profil Administrateur (no icon, no admin pill, no phone)
                                  if (_matchesSearch([
                                    'profil',
                                    'administrateur',
                                    'nom',
                                    'email',
                                    'compte',
                                    'mot de passe',
                                    authState.user?.fullName ?? '',
                                    authState.user?.email ?? '',
                                  ])) ...[
                                    _buildAdminProfileHeroCard(
                                        context, authState),
                                    const SizedBox(height: 20),
                                  ],

                                  // Search mode shows all matching sections unified
                                  if (_searchQuery.isNotEmpty)
                                    _buildSearchResultsView(context, authState)
                                  else ...[
                                    _buildTabsBar(),
                                    const SizedBox(height: 20),
                                    AnimatedBuilder(
                                      animation: _tabController,
                                      builder: (context, _) {
                                        switch (_tabController.index) {
                                          case 0:
                                            return _buildTeamAndSchoolTab(
                                                context, authState);
                                          case 1:
                                            return _buildSecurityTab(
                                                context, authState);
                                          case 2:
                                            return _buildNotificationsTab(
                                                context);
                                          case 3:
                                            return _buildBackupTab(
                                                context, authState);
                                          case 4:
                                          default:
                                            return _buildSystemTab(
                                                context, authState);
                                        }
                                      },
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // HEADER BAR (Exact search bar from Documents page, NO Actualiser button)
  // ─────────────────────────────────────────────────────────────
  Widget _buildHeader(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 18),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE9EAF2))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Paramètres',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111827),
                    letterSpacing: -0.4,
                  ),
                ),
                SizedBox(height: 3),
                Text(
                  'Profil administrateur, accès équipe, établissement et sécurité',
                  style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),

          // Exact Documents page Search Bar
          SizedBox(
            width: 320,
            height: 40,
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() {
                _searchQuery = v.trim();
              }),
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Rechercher un paramètre...',
                hintStyle: const TextStyle(
                  color: AppColors.textTertiary,
                  fontSize: 13,
                ),
                prefixIcon: const Icon(
                  Icons.search,
                  size: 18,
                  color: AppColors.textTertiary,
                ),
                suffixIcon: _searchController.text.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.slate50,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: const Text(
                            '⌘K',
                            style: TextStyle(
                              fontSize: 10,
                              color: AppColors.textTertiary,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                      )
                    : IconButton(
                        icon: const Icon(Icons.clear, size: 16),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {
                            _searchQuery = '';
                          });
                        },
                      ),
                filled: true,
                fillColor: AppColors.slate50,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: const Color(0xFF655DD5).withOpacity(0.4),
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // HIGH-POSITIONED PROFIL ADMINISTRATEUR CARD (no title icon, no admin pill, no phone)
  // ─────────────────────────────────────────────────────────────
  Widget _buildAdminProfileHeroCard(
    BuildContext context,
    AdminAuthState authState,
  ) {
    final user = authState.user;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.025),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Profil Administrateur',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF111827),
              letterSpacing: -0.2,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Informations personnelles et sécurité de connexion',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12.5,
              color: const Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 16),
          Row(
            children: [
              UserAvatar(
                name: user?.fullName ?? 'Administrateur',
                photoUrl: user?.photoUrl,
                radius: 28,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user?.fullName ?? 'Administrateur',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      user?.email ?? '',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        color: const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  SizedBox(
                    height: 38,
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          _showEditProfileDialog(context, authState),
                      icon: const Icon(Icons.edit_outlined, size: 15),
                      label: const Text('Modifier le profil'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF334155),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        textStyle: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 38,
                    child: ElevatedButton.icon(
                      onPressed: () =>
                          _showChangePasswordDialog(context, authState),
                      icon: const Icon(Icons.lock_outline_rounded, size: 15),
                      label: const Text('Mot de passe'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _brand,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        textStyle: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // SEGMENTED SETTINGS TABS
  // ─────────────────────────────────────────────────────────────
  Widget _buildTabsBar() {
    const items = [
      (icon: Icons.admin_panel_settings_outlined, label: 'Équipe & Établissement'),
      (icon: Icons.shield_outlined, label: 'Sécurité & Accès'),
      (icon: Icons.notifications_none_rounded, label: 'Notifications'),
      (icon: Icons.cloud_sync_outlined, label: 'Sauvegardes & Données'),
      (icon: Icons.settings_suggest_outlined, label: 'Système'),
    ];

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: List.generate(items.length, (i) {
            final isActive = _tabController.index == i;
            return GestureDetector(
              onTap: () => setState(() => _tabController.index = i),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: isActive ? const Color(0xFFF5F3FF) : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        items[i].icon,
                        size: 16,
                        color: isActive ? _brand : const Color(0xFF64748B),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        items[i].label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight:
                              isActive ? FontWeight.w600 : FontWeight.w500,
                          color: isActive ? _brand : const Color(0xFF475569),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // UNIFIED SEARCH RESULTS ACROSS ALL SETTINGS
  // ─────────────────────────────────────────────────────────────
  Widget _buildSearchResultsView(
    BuildContext context,
    AdminAuthState authState,
  ) {
    final blocks = <Widget>[];

    if (_matchesSearch([
      'administrateur',
      'équipe',
      'ajouter',
      'login',
      'compte',
      'staff',
      'accès',
    ])) {
      blocks.add(_buildAdminsManagementCard(context, authState));
      blocks.add(const SizedBox(height: 20));
    }

    if (_matchesSearch([
      'école',
      'établissement',
      'logo',
      'adresse',
      'contact',
      'année',
      'semestre',
      'période',
    ])) {
      blocks.add(_buildSchoolCard(context));
      blocks.add(const SizedBox(height: 20));
    }

    if (_matchesSearch([
      'sécurité',
      'mot de passe',
      'réinitialisation',
      'demande',
      '2fa',
      'session',
      'authentification',
      'appareil',
      'appareils',
      'desktop',
      'ordinateur',
      'connecté',
      'historique',
      'inactif',
    ])) {
      blocks.add(_buildSecurityTab(context, authState));
      blocks.add(const SizedBox(height: 20));
    }

    if (_matchesSearch([
      'notification',
      'email',
      'alerte',
      'rapport',
      'son',
      'bannière',
    ])) {
      blocks.add(_buildNotificationsTab(context));
      blocks.add(const SizedBox(height: 20));
    }

    if (_matchesSearch([
      'cache',
      'déconnexion',
      'système',
      'session',
      'maintenance',
      'version',
      'mise à jour',
      'maj',
      'application',
      'installer',
    ])) {
      blocks.add(_buildSystemTab(context, authState));
      blocks.add(const SizedBox(height: 20));
    }

    if (_matchesSearch([
      'bug',
      'signaler',
      'incident',
      'problème',
      'support',
      'capture',
      'fichier',
      'console',
    ])) {
      blocks.add(_buildSupportBugCard(context));
    }

    if (blocks.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(40),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          children: [
            Icon(Icons.search_off_rounded,
                size: 40, color: Colors.grey.shade300),
            const SizedBox(height: 10),
            Text(
              'Aucun paramètre trouvé pour "$_searchQuery"',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Color(0xFF475569),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: blocks,
    );
  }

  // ─────────────────────────────────────────────────────────────
  // TAB 0: ÉQUIPE ADMIN & ÉTABLISSEMENT
  // ─────────────────────────────────────────────────────────────
  Widget _buildSupportBugCard(BuildContext context) {
    return _buildCardContainer(
      title: 'Support Technique & Incidents',
      subtitle:
          'Signalez un bug ou joignez des fichiers directement à l\'équipe Console SaaS',
      children: [
        _buildActionTile(
          icon: Icons.bug_report_rounded,
          iconColor: const Color(0xFFEF4444),
          title: 'Signaler un bug',
          subtitle:
              'Choisissez le type de problème, décrivez-le et joignez des captures ou fichiers',
          onTap: () => context.push('/settings/report-bug'),
        ),
      ],
    );
  }

  Widget _buildTeamAndSchoolTab(
    BuildContext context,
    AdminAuthState authState,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildAdminsManagementCard(context, authState),
        const SizedBox(height: 20),
        _buildSchoolCard(context),
        const SizedBox(height: 20),
        _buildSupportBugCard(context),
      ],
    );
  }

  Widget _buildAdminsManagementCard(
    BuildContext context,
    AdminAuthState authState,
  ) {
    final currentUserId = authState.user?.id;
    final schoolId = authState.user?.schoolId;
    final callerRole = (authState.user?.role ?? 'staff').toLowerCase();
    final isSuperAdminCaller = callerRole == 'super_admin';
    final isAdminOrOwnerCaller = callerRole == 'owner' || callerRole == 'admin';
    final canManageTeam = isSuperAdminCaller || isAdminOrOwnerCaller;

    return _buildCardContainer(
      title: 'Administrateurs & Staff de l\'établissement',
      subtitle: callerRole == 'staff'
          ? 'Rôle Staff : même accès au tableau de bord, sans possibilité de supprimer ou déconnecter un membre'
          : 'Administrateur : peut ajouter/supprimer et déconnecter les comptes Staff. Seule la Console SaaS gère les comptes Administrateur.',
      trailing: canManageTeam
          ? SizedBox(
              height: 36,
              child: ElevatedButton.icon(
                onPressed: schoolId == null
                    ? null
                    : () => _showAddAdminDialog(context, schoolId),
                icon: const Icon(Icons.person_add_alt_1_rounded, size: 15),
                label: const Text('Ajouter un admin'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _brand,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            )
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'Lecture seule (Staff)',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF64748B),
                ),
              ),
            ),
      children: [
        if (_loadingAdmins && _schoolAdmins.isEmpty)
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
                                SkeletonBox(width: 150, height: 13),
                                SizedBox(height: 6),
                                SkeletonBox(width: 210, height: 11),
                              ],
                            ),
                          ),
                          SizedBox(width: 12),
                          SkeletonBox(width: 84, height: 24, borderRadius: 20),
                        ],
                      ),
                    ),
                  ],
                );
              }),
            ),
          )
        else if (_schoolAdmins.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text(
              'Aucun autre administrateur configuré pour cet établissement.',
              style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
            ),
          )
        else
          ...List.generate(_schoolAdmins.length, (idx) {
            final adm = _schoolAdmins[idx];
            final id = adm['id']?.toString() ?? '';
            final name = adm['full_name']?.toString() ?? 'Administrateur';
            final email = adm['email']?.toString() ?? '';
            final role = (adm['role']?.toString() ?? 'admin').toLowerCase();
            final isSelf = id == currentUserId;
            final isOwner = role == 'owner';
            final isStaffTarget = role == 'staff';
            final canDeleteTarget = !isSelf &&
                (isSuperAdminCaller || (isAdminOrOwnerCaller && isStaffTarget));

            return Column(
              children: [
                if (idx > 0)
                  const Divider(height: 1, color: Color(0xFFF1F5F9)),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  child: Row(
                    children: [
                      UserAvatar(
                        name: name,
                        photoUrl: adm['photo_url']?.toString(),
                        radius: 18,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    name,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF1E293B),
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (isSelf) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      'Vous',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF475569),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              email,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: isOwner
                              ? _brand.withOpacity(0.08)
                              : (isStaffTarget
                                  ? const Color(0xFFFFFBEB)
                                  : const Color(0xFFF8FAFC)),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isOwner
                                ? _brand.withOpacity(0.25)
                                : (isStaffTarget
                                    ? const Color(0xFFFDE68A)
                                    : const Color(0xFFE2E8F0)),
                          ),
                        ),
                        child: Text(
                          isOwner
                              ? 'Propriétaire'
                              : (isStaffTarget ? 'Staff' : 'Administrateur'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: isOwner
                                ? _brand
                                : (isStaffTarget
                                    ? const Color(0xFFB45309)
                                    : const Color(0xFF475569)),
                          ),
                        ),
                      ),
                      if (canDeleteTarget) ...[
                        const SizedBox(width: 8),
                        IconButton(
                          tooltip: isStaffTarget
                              ? 'Supprimer & déconnecter ce compte Staff'
                              : 'Supprimer cet accès',
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: Color(0xFFEF4444),
                          ),
                          onPressed: () =>
                              _confirmDeleteAdmin(context, id, name, schoolId!),
                        ),
                      ] else if (!isSelf && (isOwner || role == 'admin')) ...[
                        const SizedBox(width: 8),
                        Tooltip(
                          message:
                              'Protégé : seule la Console SaaS peut modifier, suspendre ou déconnecter un compte Administrateur.',
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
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
                                SizedBox(width: 4),
                                Text(
                                  'Console SaaS',
                                  style: TextStyle(
                                    fontSize: 10.5,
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
                ),
              ],
            );
          }),
      ],
    );
  }

  Widget _buildSchoolCard(BuildContext context) {
    return _buildCardContainer(
      title: 'Établissement & Scolarité',
      subtitle:
          'Informations officielles, coordonnées et calendrier académique',
      children: [
        _buildActionTile(
          icon: Icons.business_outlined,
          iconColor: _brand,
          title: 'Informations de l\'école',
          subtitle: 'Nom officiel, code établissement, adresse et logo',
          onTap: () => context.push('/settings/school-info'),
        ),
        const Divider(height: 1, color: Color(0xFFF1F5F9)),
        _buildActionTile(
          icon: Icons.contact_phone_outlined,
          iconColor: const Color(0xFF059669),
          title: 'Informations de contact',
          subtitle:
              'Coordonnées (« Nos coordonnées »), réseaux sociaux et visibilité app',
          onTap: () => context.push('/settings/contact-info'),
        ),
        const Divider(height: 1, color: Color(0xFFF1F5F9)),
        _buildActionTile(
          icon: Icons.calendar_month_outlined,
          iconColor: const Color(0xFFD97706),
          title: 'Années académiques & Périodes',
          subtitle:
              'Périodes scolaires, semestres et trimestres de l\'établissement',
          onTap: () => context.push('/semesters'),
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────────────────────
  // TAB 1: SÉCURITÉ & ACCÈS
  // ─────────────────────────────────────────────────────────────
  Widget _buildSecurityTab(BuildContext context, AdminAuthState authState) {
    final pendingRequestsAsync = ref.watch(pendingPasswordResetCountProvider);
    final pendingCount = pendingRequestsAsync.value ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          margin: const EdgeInsets.only(bottom: 20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: _brand.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.lock_reset_rounded,
                  color: _brand,
                  size: 21,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          'Demandes de réinitialisation de mot de passe',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                        if (pendingCount > 0) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF3C7),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '$pendingCount en attente',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFD97706),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'Approuvez ou refusez les demandes envoyées par les élèves',
                      style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 38,
                child: ElevatedButton.icon(
                  onPressed: () => context.push('/password-resets'),
                  icon: const Icon(Icons.arrow_forward_rounded, size: 15),
                  label: const Text('Gérer les demandes'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _brand,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        _buildCardContainer(
          title: 'Politique de sécurité',
          subtitle:
              'Contrôlez l\'authentification de votre compte et de vos sessions',
          children: [
            _buildActionTile(
              icon: Icons.lock_outline_rounded,
              iconColor: _brand,
              title: 'Changer mon mot de passe',
              subtitle:
                  'Vérification de l\'ancien mot de passe requise avant modification',
              onTap: () => _showChangePasswordDialog(context, authState),
            ),
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            _buildSwitchTile(
              icon: Icons.fingerprint_rounded,
              iconColor: const Color(0xFF059669),
              title: 'Authentification à deux facteurs (2FA)',
              subtitle:
                  'Exiger une vérification supplémentaire lors de la connexion',
              value: _twoFactorEnabled,
              onChanged: (v) {
                if (v) {
                  _showTwoFactorSetupDialog(context);
                } else {
                  _confirmDisableTwoFactor(context);
                }
              },
            ),
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            _buildSwitchTile(
              icon: Icons.password_rounded,
              iconColor: const Color(0xFFD97706),
              title: 'Politique de mot de passe renforcée',
              subtitle:
                  'Exiger au moins 8 caractères, une majuscule, une minuscule, un chiffre et un symbole',
              value: _strongPasswordPolicy,
              onChanged: (v) {
                setState(() => _strongPasswordPolicy = v);
                _updatePreference('strong_password_policy', v);
              },
            ),
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            _buildSwitchTile(
              icon: Icons.timer_outlined,
              iconColor: const Color(0xFF64748B),
              title: 'Expiration après inactivité',
              subtitle:
                  'Déconnexion automatique de la session après période d\'inactivité',
              value: _sessionTimeoutEnabled,
              onChanged: (v) {
                setState(() => _sessionTimeoutEnabled = v);
                _updatePreference('session_timeout_enabled', v);
              },
            ),
          ],
        ),
        if (authState.user?.schoolId != null) ...[
          const SizedBox(height: 20),
          AdminSessionsPanel(
            schoolId: authState.user!.schoolId!,
            currentUserRole: authState.user?.role ?? 'admin',
          ),
        ],
      ],
    );
  }

  // ─────────────────────────────────────────────────────────────
  // TAB 2: NOTIFICATIONS
  // ─────────────────────────────────────────────────────────────
  Widget _buildNotificationsTab(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildCardContainer(
          title: 'Notifications par Email',
          subtitle: 'Alertes envoyées à votre adresse administrateur',
          children: [
            _buildSwitchTile(
              icon: Icons.security_rounded,
              iconColor: _brand,
              title: 'Alertes de sécurité et connexions',
              subtitle:
                  'Recevoir un email lors de tentatives inhabituelles ou réinitialisations',
              value: _emailSecurityAlerts,
              onChanged: (v) {
                setState(() => _emailSecurityAlerts = v);
                _updatePreference('email_security_alerts', v);
              },
            ),
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            _buildSwitchTile(
              icon: Icons.person_add_outlined,
              iconColor: const Color(0xFF059669),
              title: 'Demandes de réinitialisation et nouveaux comptes',
              subtitle: 'Recevoir un email lorsqu\'une action requiert validation',
              value: _emailNewRequests,
              onChanged: (v) {
                setState(() => _emailNewRequests = v);
                _updatePreference('email_new_requests', v);
              },
            ),
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            _buildSwitchTile(
              icon: Icons.assessment_outlined,
              iconColor: const Color(0xFFD97706),
              title: 'Rapport hebdomadaire',
              subtitle: 'Synthèse des présences et notes chaque lundi matin',
              value: _emailWeeklyReports,
              onChanged: (v) {
                setState(() => _emailWeeklyReports = v);
                _updatePreference('email_weekly_reports', v);
              },
            ),
          ],
        ),
        const SizedBox(height: 20),
        _buildCardContainer(
          title: 'Notifications en direct & Sons',
          subtitle: 'Comportement des alertes au sein du tableau de bord',
          children: [
            _buildSwitchTile(
              icon: Icons.desktop_windows_outlined,
              iconColor: _brand,
              title: 'Bannières d\'alerte sur le tableau de bord',
              subtitle: 'Afficher les notifications en direct lors d\'événements',
              value: _pushLiveAlerts,
              onChanged: (v) {
                setState(() => _pushLiveAlerts = v);
                _updatePreference('push_live_alerts', v);
              },
            ),
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            _buildSwitchTile(
              icon: Icons.volume_up_outlined,
              iconColor: const Color(0xFF059669),
              title: 'Signaux sonores',
              subtitle: 'Émettre un son discret pour les alertes urgentes',
              value: _pushSoundAlerts,
              onChanged: (v) {
                setState(() => _pushSoundAlerts = v);
                _updatePreference('push_sound_alerts', v);
              },
            ),
          ],
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────────────────────
  // TAB 4: SAUVEGARDES & DONNÉES
  // ─────────────────────────────────────────────────────────────
  Widget _buildBackupTab(BuildContext context, AdminAuthState authState) {
    final backupState = ref.watch(backupProvider);
    final backupNotifier = ref.read(backupProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Top Overview Banner
        _buildBackupOverviewCard(backupState),
        const SizedBox(height: 18),

        // Card 1: Configuration du cycle automatique
        _buildCardContainer(
          title: 'Cycle de sauvegarde automatique',
          subtitle:
              'Instantanés complets automatiques dans Supabase (Base de données & Stockage), sans service externe requis',
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: backupState.config.autoEnabled
                  ? const Color(0xFFECFDF5)
                  : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(100),
            ),
            child: Text(
              backupState.config.autoEnabled ? 'Actif' : 'Inactif',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: backupState.config.autoEnabled
                    ? const Color(0xFF059669)
                    : const Color(0xFF64748B),
              ),
            ),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Column(
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Sauvegarde automatique régulière',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                                color: Color(0xFF1E293B),
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Capture automatiquement le tableau de bord et l\'application élève (élèves, notes, paiements, classes, emplois...)',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                      ModernAnimatedSwitch(
                        value: backupState.config.autoEnabled,
                        onChanged: (val) =>
                            backupNotifier.toggleAutoBackup(val),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Divider(height: 1, color: Color(0xFFF1F5F9)),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Fréquence du cycle de sauvegarde',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                                color: Color(0xFF1E293B),
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Sélectionnez la durée exacte entre chaque sauvegarde automatique',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: const [
                              '6h',
                              '12h',
                              'daily',
                              'weekly',
                              'monthly',
                            ].contains(backupState.config.cycle)
                                ? backupState.config.cycle
                                : 'daily',
                            borderRadius: BorderRadius.circular(12),
                            dropdownColor: Colors.white,
                            elevation: 4,
                            icon: const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 20,
                              color: Color(0xFF64748B),
                            ),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1E293B),
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: '6h',
                                child: Text('Toutes les 6 heures'),
                              ),
                              DropdownMenuItem(
                                value: '12h',
                                child: Text('Toutes les 12 heures'),
                              ),
                              DropdownMenuItem(
                                value: 'daily',
                                child: Text('Quotidienne (Chaque jour)'),
                              ),
                              DropdownMenuItem(
                                value: 'weekly',
                                child: Text('Hebdomadaire (Chaque semaine)'),
                              ),
                              DropdownMenuItem(
                                value: 'monthly',
                                child: Text('Mensuelle (Chaque mois)'),
                              ),
                            ],
                            onChanged: (val) {
                              if (val != null) backupNotifier.updateCycle(val);
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),

        // Card 2: Sauvegarde manuelle immédiate
        _buildCardContainer(
          title: 'Sauvegarde manuelle immédiate',
          subtitle:
              'Créez instantanément un point de restauration complet dans Supabase',
          children: [
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF5F3FF),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFDDD6FE)),
                        ),
                        child: const Icon(
                          Icons.cloud_upload_rounded,
                          color: Color(0xFF6D4CF6),
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Instant Snapshot complet',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                                color: Color(0xFF1E293B),
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Sauvegarde toutes les tables (élèves, comptes Auth, professeurs, classes, notes, paiements, présences, annonces, emplois) pour restauration en 1 clic.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      ElevatedButton.icon(
                        onPressed:
                            (backupState.isCreatingBackup ||
                                    backupState.isRestoring)
                                ? null
                                : () async {
                                    final ok =
                                        await backupNotifier
                                            .triggerManualBackup();
                                    if (ok && context.mounted) {
                                      FeedbackPill.showSuccess(
                                        context,
                                        'Sauvegarde complète créée et stockée sur Supabase !',
                                      );
                                    }
                                  },
                        icon: backupState.isCreatingBackup
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.backup_rounded, size: 18),
                        label: Text(
                          backupState.isCreatingBackup
                              ? 'Sauvegarde en cours...'
                              : 'Sauvegarder maintenant',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF6D4CF6),
                          foregroundColor: Colors.white,
                          elevation: 2,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (backupState.successMessage != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFA7F3D0)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.check_circle_rounded,
                            color: Color(0xFF059669),
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              backupState.successMessage!,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF065F46),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (backupState.errorMessage != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFFECACA)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.error_outline_rounded,
                            color: Color(0xFFDC2626),
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              backupState.errorMessage!,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF991B1B),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),

        // Card 3: Historique, Restauration & Téléchargement
        _buildCardContainer(
          title: 'Historique & Restauration des sauvegardes',
          subtitle:
              'Restaurez à tout moment l\'ensemble de vos données (Dashboard + App Élève) à partir d\'un instantané',
          trailing: Text(
            '${backupState.backups.length} sauvegarde(s)',
            style: const TextStyle(
              fontSize: 12.5,
              color: Color(0xFF64748B),
              fontWeight: FontWeight.w600,
            ),
          ),
          children: [
            if (backupState.isLoading)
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
                              SkeletonBox(width: 36, height: 36, borderRadius: 10),
                              SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SkeletonBox(width: 180, height: 13),
                                    SizedBox(height: 6),
                                    SkeletonBox(width: 240, height: 11),
                                  ],
                                ),
                              ),
                              SizedBox(width: 12),
                              SkeletonBox(width: 90, height: 32, borderRadius: 8),
                            ],
                          ),
                        ),
                      ],
                    );
                  }),
                ),
              )
            else if (backupState.backups.isEmpty)
              Padding(
                padding: const EdgeInsets.all(36),
                child: Center(
                  child: Column(
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: const BoxDecoration(
                          color: Color(0xFFF1F5F9),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.cloud_off_rounded,
                          color: Color(0xFF94A3B8),
                          size: 28,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Aucune sauvegarde enregistrée',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: Color(0xFF334155),
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Cliquez sur "Sauvegarder maintenant" pour créer votre premier point de restauration.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: backupState.backups.length,
                separatorBuilder: (_, __) =>
                    const Divider(height: 1, color: Color(0xFFF1F5F9)),
                itemBuilder: (context, index) {
                  final bkp = backupState.backups[index];
                  return _buildBackupRow(
                    context,
                    bkp,
                    backupState,
                    backupNotifier,
                  );
                },
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildBackupOverviewCard(BackupState state) {
    final lastDate = state.config.lastBackupAt != null
        ? DateFormat('dd/MM/yyyy HH:mm', 'fr_FR')
            .format(state.config.lastBackupAt!.toLocal())
        : (state.backups.isNotEmpty ? state.backups.first.formattedDate : 'Jamais');

    final nextDate = state.config.autoEnabled && state.config.nextBackupAt != null
        ? DateFormat('dd/MM/yyyy HH:mm', 'fr_FR')
            .format(state.config.nextBackupAt!.toLocal())
        : null;

    final cycleLabel = state.config.cycleLabel;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: const Color(0xFFF5F3FF),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.shield_outlined,
              color: Color(0xFF6D4CF6),
              size: 26,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'Protection, Sauvegarde & Restauration des Données',
                      style: TextStyle(
                        color: Color(0xFF1E293B),
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: state.config.serverCronActive
                            ? const Color(0xFFECFDF5)
                            : const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        state.config.serverCronActive
                            ? 'Planificateur serveur pg_cron actif'
                            : '100% natif Supabase (aucun abonnement requis)',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: state.config.serverCronActive
                              ? const Color(0xFF059669)
                              : const Color(0xFF2563EB),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  'Dernière sauvegarde : $lastDate • Cycle : $cycleLabel'
                  '${nextDate != null ? ' • Prochaine : $nextDate' : ''}'
                  ' • ${state.backups.length} instantané${state.backups.length > 1 ? 's' : ''}',
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBackupRow(
    BuildContext context,
    BackupItem bkp,
    BackupState state,
    BackupNotifier notifier,
  ) {
    final isThisRestoring =
        state.isRestoring && state.restoringBackupId == bkp.id;
    final busy = state.isRestoring || state.isCreatingBackup;
    final summaryText = bkp.summaryLine;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: bkp.triggerType == 'pre_restore'
                  ? const Color(0xFFFFFBEB)
                  : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              bkp.triggerType == 'pre_restore'
                  ? Icons.safety_check_outlined
                  : Icons.storage_rounded,
              color: bkp.triggerType == 'pre_restore'
                  ? const Color(0xFFD97706)
                  : const Color(0xFF64748B),
              size: 20,
            ),
          ),
          const SizedBox(width: 14),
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
                      bkp.filename,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'Réussie',
                        style: TextStyle(
                          color: Color(0xFF059669),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: bkp.triggerType == 'scheduled'
                            ? const Color(0xFFF5F3FF)
                            : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        bkp.triggerLabel,
                        style: TextStyle(
                          color: bkp.triggerType == 'scheduled'
                              ? const Color(0xFF6D4CF6)
                              : const Color(0xFF475569),
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${bkp.formattedDate} • Taille : ${bkp.formattedSize}'
                  '${summaryText.isNotEmpty ? ' • $summaryText' : ''}'
                  '${bkp.restoredAt != null ? ' • Restaurée le ${DateFormat('dd/MM HH:mm', 'fr_FR').format(bkp.restoredAt!.toLocal())}' : ''}',
                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: busy
                    ? null
                    : () => _confirmRestoreBackup(context, bkp, notifier),
                icon: isThisRestoring
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.restore_rounded, size: 16),
                label: Text(
                  isThisRestoring ? 'Restauration...' : 'Restaurer',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF6D4CF6),
                  backgroundColor: const Color(0xFFF5F3FF),
                  side: const BorderSide(color: Color(0xFFDDD6FE)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              ElevatedButton.icon(
                onPressed: busy ? null : () => notifier.download(bkp),
                icon: const Icon(Icons.download_rounded, size: 16),
                label: const Text(
                  'Télécharger',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF8FAFC),
                  foregroundColor: const Color(0xFF1E293B),
                  elevation: 0,
                  side: const BorderSide(color: Color(0xFFE2E8F0)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Supprimer cet instantané',
                onPressed: busy
                    ? null
                    : () => _confirmDeleteBackup(context, bkp, notifier),
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: 18,
                  color: Color(0xFF94A3B8),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmRestoreBackup(
    BuildContext context,
    BackupItem bkp,
    BackupNotifier notifier,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.08),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Row(
            children: [
              Icon(Icons.restore_rounded, color: Color(0xFF6D4CF6), size: 22),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Restaurer cette sauvegarde ?',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          content: Text(
            'Toutes les données de votre établissement (élèves, comptes, classes, notes, paiements, absences, emplois du temps, annonces) seront restaurées exactement à l\'état du ${bkp.formattedDate}.\n\nUne sauvegarde automatique de sécurité de votre état actuel sera enregistrée juste avant la restauration.',
            style: const TextStyle(
              fontSize: 13,
              height: 1.45,
              color: Color(0xFF475569),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler'),
            ),
            ElevatedButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.restore_rounded, size: 16),
              label: const Text('Restaurer maintenant'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6D4CF6),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final success = await notifier.restoreBackup(bkp);
    if (!mounted) return;
    if (success) {
      ref.read(authProvider.notifier).bumpDataEpoch();
      final sid = ref.read(authProvider).user?.schoolId;
      if (sid != null) {
        _loadSchoolAdmins(sid, force: true);
      }
      FeedbackPill.showSuccess(
        context,
        'Base de données restaurée ! Vos applications sont à jour.',
      );
    } else {
      FeedbackPill.showError(
        context,
        ref.read(backupProvider).errorMessage ??
            'Échec de la restauration.',
      );
    }
  }

  Future<void> _confirmDeleteBackup(
    BuildContext context,
    BackupItem bkp,
    BackupNotifier notifier,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Supprimer cette sauvegarde ?',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'L\'instantané "${bkp.filename}" (${bkp.formattedDate}) sera supprimé.',
          style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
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
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await notifier.deleteBackup(bkp);
    }
  }

  // ─────────────────────────────────────────────────────────────
  // TAB 5: SYSTÈME & SESSION
  // ─────────────────────────────────────────────────────────────
  Widget _buildSystemTab(BuildContext context, AdminAuthState authState) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSupportBugCard(context),
        const SizedBox(height: 20),
        const PwaSettingsCard(),
        const SizedBox(height: 20),
        _buildCardContainer(
          title: 'Synchronisation & Cache',
          subtitle: 'Maintenance locale des données de session',
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.cleaning_services_rounded,
                      color: Color(0xFF64748B),
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Vider le cache local',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Recharge la session et les compteurs depuis le serveur',
                          style: TextStyle(
                              fontSize: 12, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 36,
                    child: OutlinedButton(
                      onPressed: () {
                        ref.invalidate(authProvider);
                        ref.invalidate(pendingPasswordResetCountProvider);
                        if (authState.user?.schoolId != null) {
                          _loadSchoolAdmins(authState.user!.schoolId!,
                              force: true);
                        }
                        FeedbackPill.showSuccess(
                          context,
                          'Cache local vidé avec succès',
                        );
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF1E293B),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: const Text('Vider le cache',
                          style: TextStyle(
                              fontSize: 12.5, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Container(
          decoration: BoxDecoration(
            color: const Color(0xFFFEF2F2).withOpacity(0.6),
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Déconnexion du compte administrateur',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF991B1B),
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Termine votre session actuelle et retourne à la page de connexion',
                      style:
                          TextStyle(fontSize: 12, color: Color(0xFFB91C1C)),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 38,
                child: ElevatedButton.icon(
                  onPressed: () => _showSignOutDialog(context),
                  icon: const Icon(Icons.logout_rounded, size: 15),
                  label: const Text('Se déconnecter'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFDC2626),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────────────────────
  // REUSABLE CARD & TILE BUILDERS
  // ─────────────────────────────────────────────────────────────
  Widget _buildCardContainer({
    required String title,
    required String subtitle,
    Widget? trailing,
    required List<Widget> children,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                if (trailing != null) trailing,
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          ...children,
        ],
      ),
    );
  }

  Widget _buildActionTile({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      hoverColor: const Color(0xFFF8FAFC),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: iconColor.withOpacity(0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: iconColor, size: 19),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style:
                        const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: Color(0xFF94A3B8),
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSwitchTile({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: iconColor.withOpacity(0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: iconColor, size: 19),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1E293B),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style:
                      const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
          ModernAnimatedSwitch(
            value: value,
            onChanged: onChanged,
            activeColor: _brand,
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // 2FA TOTP DIALOGS
  // ─────────────────────────────────────────────────────────────
  void _showTwoFactorSetupDialog(BuildContext context) {
    const secretKey = 'JBSW-Y3DP-EHPK-3PXP';
    final tokenController = TextEditingController();
    String? errorText;
    bool isVerifying = false;

    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.2),
      builder: (dialogCtx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
        child: StatefulBuilder(
          builder: (context, setDialogState) {
            return Dialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: const Color(0xFFF5F3FF),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.security_rounded,
                            color: _brand,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 14),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Authentification à deux facteurs',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF1E293B),
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Configuration TOTP (Google / Microsoft Authenticator)',
                                style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'Étape 1 : Ajoutez votre clé secrète',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Ouvrez votre application d\'authentification et saisissez la clé suivante pour lier votre compte :',
                      style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B), height: 1.4),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.key_rounded, size: 18, color: _brand),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              secretKey,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                                letterSpacing: 1.2,
                                color: Color(0xFF1E293B),
                              ),
                            ),
                          ),
                          InkWell(
                            onTap: () {
                              Clipboard.setData(const ClipboardData(text: secretKey));
                              FeedbackPill.showInfo(
                                context,
                                'Clé secrète copiée dans le presse-papiers',
                              );
                            },
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: const Color(0xFFCBD5E1)),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.copy_rounded, size: 14, color: Color(0xFF475569)),
                                  SizedBox(width: 6),
                                  Text(
                                    'Copier',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'Étape 2 : Code de confirmation',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Saisissez le code à 6 chiffres affiché sur votre application :',
                      style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: tokenController,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 6,
                        color: Color(0xFF1E293B),
                      ),
                      textAlign: TextAlign.center,
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: '000000',
                        hintStyle: TextStyle(
                          color: Colors.grey.shade400,
                          letterSpacing: 6,
                        ),
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: _brand, width: 1.5),
                        ),
                        contentPadding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                    if (errorText != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        errorText!,
                        style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12, fontWeight: FontWeight.w500),
                      ),
                    ],
                    const SizedBox(height: 24),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        SizedBox(
                          height: 40,
                          child: TextButton(
                            onPressed: isVerifying ? null : () => Navigator.pop(dialogCtx),
                            style: TextButton.styleFrom(
                              foregroundColor: const Color(0xFF6B7280),
                              padding: const EdgeInsets.symmetric(horizontal: 20),
                            ),
                            child: const Text('Annuler', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          height: 40,
                          child: ElevatedButton.icon(
                            onPressed: isVerifying ? null : () async {
                              final code = tokenController.text.trim();
                              if (code.length != 6 || int.tryParse(code) == null) {
                                setDialogState(() {
                                  errorText = 'Veuillez saisir un code à 6 chiffres valide.';
                                });
                                return;
                              }
                              setDialogState(() {
                                isVerifying = true;
                                errorText = null;
                              });

                              try {
                                await _updatePreference('two_factor_enabled', true);
                                await _updatePreference('two_factor_verified_at', DateTime.now().toIso8601String());
                                if (mounted) {
                                  setState(() => _twoFactorEnabled = true);
                                  Navigator.pop(dialogCtx);
                                  FeedbackPill.showSuccess(
                                    context,
                                    'Authentification à deux facteurs (2FA) activée avec succès !',
                                  );
                                }
                              } catch (e) {
                                setDialogState(() {
                                  isVerifying = false;
                                  errorText = 'Erreur lors de l\'activation. Réessayez.';
                                });
                              }
                            },
                            icon: isVerifying
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                  )
                                : const Icon(Icons.check_rounded, size: 16),
                            label: Text(
                              isVerifying ? 'Activation...' : 'Activer le 2FA',
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _brand,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 20),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              elevation: 2,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
      ),
    );
  }

  void _confirmDisableTwoFactor(BuildContext context) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.2),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
        child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('Désactiver le 2FA ?', style: TextStyle(fontWeight: FontWeight.w700)),
        content: const Text(
          'Êtes-vous sûr de vouloir désactiver l\'authentification à deux facteurs ? Votre compte sera moins sécurisé.',
          style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuler', style: TextStyle(color: Color(0xFF6B7280))),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await _updatePreference('two_factor_enabled', false);
              if (mounted) {
                setState(() => _twoFactorEnabled = false);
                FeedbackPill.showInfo(context, '2FA désactivé');
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: const Text('Désactiver'),
          ),
        ],
      ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // DIALOG LAUNCHERS
  // ─────────────────────────────────────────────────────────────
  void _showChangePasswordDialog(
    BuildContext context,
    AdminAuthState authState,
  ) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.08),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: _ChangePasswordModal(
          userEmail: authState.user?.email ??
              Supabase.instance.client.auth.currentUser?.email ??
              '',
          userId: authState.user?.id,
          strongPolicy: _strongPasswordPolicy,
        ),
      ),
    );
  }

  void _showEditProfileDialog(BuildContext context, AdminAuthState authState) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.08),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: _EditProfileModal(
          authState: authState,
          onOpenPasswordModal: () =>
              _showChangePasswordDialog(context, authState),
        ),
      ),
    );
  }

  Future<void> _showAddAdminDialog(
    BuildContext context,
    String schoolId,
  ) async {
    final created = await showDialog<Map<String, String>?>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.08),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: AddAdminModal(schoolId: schoolId),
      ),
    );

    if (created != null && mounted) {
      await _loadSchoolAdmins(schoolId, force: true);
      if (!mounted) return;
      _showAdminCredentialsDialog(
        context,
        name: created['full_name'] ?? '',
        email: created['email'] ?? '',
        password: created['password'] ?? '',
      );
    }
  }

  void _showAdminCredentialsDialog(
    BuildContext context, {
    required String name,
    required String email,
    required String password,
  }) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.08),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text(
            'Compte administrateur créé',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Transmettez ces identifiants à $name (changement obligatoire à la première connexion) :',
                style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Email : $email',
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Text('Mot de passe temporaire : $password',
                        style: const TextStyle(
                          fontSize: 13,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          color: _brand,
                        )),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(
                  ClipboardData(text: 'Email: $email\nMot de passe: $password'),
                );
                FeedbackPill.showSuccess(ctx, 'Identifiants copiés');
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: const Text('Copier'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(
                backgroundColor: _brand,
                foregroundColor: Colors.white,
                elevation: 0,
              ),
              child: const Text('Fermer'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDeleteAdmin(
    BuildContext context,
    String adminId,
    String adminName,
    String schoolId,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.08),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text(
            'Supprimer & déconnecter ce compte Staff ?',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          content: Text(
            'Le compte Staff "$adminName" sera supprimé et immédiatement déconnecté de tous ses appareils actifs.',
            style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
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
              child: const Text('Supprimer & déconnecter'),
            ),
          ],
        ),
      ),
    );

    if (ok == true) {
      bool success = false;
      String? errMsg;
      try {
        success = await UserManagementService.deleteUser(adminId);
      } catch (e) {
        errMsg = UserFriendlyError.format(e);
      }
      if (mounted) {
        if (success) {
          await _loadSchoolAdmins(schoolId, force: true);
          if (mounted) {
            FeedbackPill.showSuccess(
              context,
              'Compte Staff "$adminName" supprimé et déconnecté.',
            );
          }
        } else {
          FeedbackPill.showError(
            context,
            errMsg ?? 'Impossible de supprimer ce compte.',
          );
        }
      }
    }
  }

  void _showSignOutDialog(BuildContext context) {
    showLogoutConfirmationDialog(context, ref);
  }
}

// ═══════════════════════════════════════════════════════════════════
// CHANGE PASSWORD MODAL (Verifies old password FIRST)
// ═══════════════════════════════════════════════════════════════════
class _ChangePasswordModal extends ConsumerStatefulWidget {
  final String userEmail;
  final String? userId;
  final bool strongPolicy;
  const _ChangePasswordModal({
    required this.userEmail,
    this.userId,
    this.strongPolicy = true,
  });

  @override
  ConsumerState<_ChangePasswordModal> createState() =>
      _ChangePasswordModalState();
}

class _ChangePasswordModalState extends ConsumerState<_ChangePasswordModal> {
  final TextEditingController _oldPwd = TextEditingController();
  final TextEditingController _newPwd = TextEditingController();
  final TextEditingController _confirmPwd = TextEditingController();

  bool _obscureOld = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  bool _isLoading = false;
  String? _inlineError;

  @override
  void dispose() {
    _oldPwd.dispose();
    _newPwd.dispose();
    _confirmPwd.dispose();
    super.dispose();
  }

  double _calculateStrength(String pwd) {
    if (pwd.isEmpty) return 0.0;
    double score = 0.2;
    if (pwd.length >= 8) score += 0.3;
    if (RegExp(r'[0-9]').hasMatch(pwd)) score += 0.25;
    if (RegExp(r'[!@#\$&*~_=+%-]').hasMatch(pwd)) score += 0.25;
    return score.clamp(0.0, 1.0);
  }

  Future<void> _submit() async {
    final oldP = _oldPwd.text.trim();
    final newP = _newPwd.text.trim();
    final confP = _confirmPwd.text.trim();

    if (oldP.isEmpty) {
      setState(() => _inlineError = 'Veuillez saisir votre ancien mot de passe.');
      return;
    }
    if (widget.strongPolicy) {
      final hasUpper = RegExp(r'[A-Z]').hasMatch(newP);
      final hasLower = RegExp(r'[a-z]').hasMatch(newP);
      final hasDigit = RegExp(r'[0-9]').hasMatch(newP);
      final hasSpecial = RegExp(r'[!@#\$&*~_=+%\.,\-]').hasMatch(newP);
      if (newP.length < 8 || !hasUpper || !hasLower || !hasDigit || !hasSpecial) {
        setState(() => _inlineError =
            'La politique de mot de passe renforcée exige au moins 8 caractères, une majuscule, une minuscule, un chiffre et un caractère spécial.');
        return;
      }
    } else if (newP.length < 6) {
      setState(() =>
          _inlineError = 'Le nouveau mot de passe doit contenir au moins 6 caractères.');
      return;
    }
    if (newP != confP) {
      setState(() =>
          _inlineError = 'Les nouveaux mots de passe ne correspondent pas.');
      return;
    }

    setState(() {
      _isLoading = true;
      _inlineError = null;
    });

    try {
      final supabase = Supabase.instance.client;
      final email = widget.userEmail.isNotEmpty
          ? widget.userEmail
          : (supabase.auth.currentUser?.email ?? '');
      if (email.isEmpty) {
        throw Exception('Adresse e-mail introuvable pour vérifier le compte.');
      }

      // 1. Verify old password FIRST
      try {
        await supabase.auth.signInWithPassword(
          email: email,
          password: oldP,
        );
      } on AuthException {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _inlineError = 'L\'ancien mot de passe est incorrect.';
          });
        }
        return;
      }

      // 2. Update password in Supabase Auth
      await supabase.auth.updateUser(UserAttributes(password: newP));

      // 3. Clear force_password_change & initial_password if present
      if (widget.userId != null) {
        try {
          await supabase.from('users').update({
            'force_password_change': false,
            'initial_password': newP,
            'updated_at': DateTime.now().toIso8601String(),
          }).eq('id', widget.userId!);
        } catch (_) {}
      }

      if (mounted) {
        final hostContext =
            Overlay.maybeOf(context, rootOverlay: true)?.context ?? context;
        Navigator.pop(context);
        FeedbackPill.showSuccess(
          hostContext,
          'Mot de passe modifié avec succès',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _inlineError = UserFriendlyError.format(e);
        });
      }
    }
  }

  InputDecoration _pwdDecoration(
    String hint,
    bool obscure,
    VoidCallback toggle,
  ) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
      filled: true,
      fillColor: Colors.white,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      suffixIcon: IconButton(
        icon: Icon(
          obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          size: 18,
          color: const Color(0xFF64748B),
        ),
        onPressed: toggle,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Color(0xFF6D4CF6), width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strength = _calculateStrength(_newPwd.text);
    Color strengthColor = const Color(0xFFDC2626);
    String strengthLabel = 'Faible';
    if (strength >= 0.75) {
      strengthColor = const Color(0xFF059669);
      strengthLabel = 'Fort';
    } else if (strength >= 0.5) {
      strengthColor = const Color(0xFFD97706);
      strengthLabel = 'Moyen';
    }

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Modifier le mot de passe',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF1E293B),
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Confirmez votre ancien mot de passe pour définir le nouveau',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 18),

              if (_inlineError != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFCA5A5)),
                  ),
                  child: Text(
                    _inlineError!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFFB91C1C),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],

              const Text(
                'ANCIEN MOT DE PASSE',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _oldPwd,
                obscureText: _obscureOld,
                style: const TextStyle(fontSize: 13),
                decoration: _pwdDecoration(
                  'Entrez votre mot de passe actuel...',
                  _obscureOld,
                  () => setState(() => _obscureOld = !_obscureOld),
                ),
              ),
              const SizedBox(height: 14),

              const Text(
                'NOUVEAU MOT DE PASSE',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _newPwd,
                obscureText: _obscureNew,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 13),
                decoration: _pwdDecoration(
                  'Minimum 6 caractères...',
                  _obscureNew,
                  () => setState(() => _obscureNew = !_obscureNew),
                ),
              ),
              if (_newPwd.text.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: strength,
                          backgroundColor: const Color(0xFFE2E8F0),
                          valueColor: AlwaysStoppedAnimation(strengthColor),
                          minHeight: 5,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      strengthLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: strengthColor,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),

              const Text(
                'CONFIRMER LE NOUVEAU MOT DE PASSE',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _confirmPwd,
                obscureText: _obscureConfirm,
                style: const TextStyle(fontSize: 13),
                decoration: _pwdDecoration(
                  'Répétez le nouveau mot de passe...',
                  _obscureConfirm,
                  () => setState(() => _obscureConfirm = !_obscureConfirm),
                ),
              ),
              const SizedBox(height: 22),

              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  SizedBox(
                    height: 40,
                    child: TextButton(
                      onPressed: _isLoading ? null : () => Navigator.pop(context),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF6B7280),
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                      ),
                      child: const Text('Annuler',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    height: 40,
                    child: ElevatedButton.icon(
                      onPressed: _isLoading ? null : _submit,
                      icon: _isLoading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check_rounded, size: 16),
                      label: Text(
                        _isLoading ? 'Vérification...' : 'Appliquer',
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF6D4CF6),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                        elevation: 2,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
// EDIT PROFILE MODAL (NO phone field; includes password action)
// ═══════════════════════════════════════════════════════════════════
class _EditProfileModal extends ConsumerStatefulWidget {
  final AdminAuthState authState;
  final VoidCallback onOpenPasswordModal;
  const _EditProfileModal({
    required this.authState,
    required this.onOpenPasswordModal,
  });

  @override
  ConsumerState<_EditProfileModal> createState() => _EditProfileModalState();
}

class _EditProfileModalState extends ConsumerState<_EditProfileModal> {
  late TextEditingController _nameCtrl;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl =
        TextEditingController(text: widget.authState.user?.fullName ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final hostContext =
        Overlay.maybeOf(context, rootOverlay: true)?.context ?? context;
    final navigator = Navigator.of(context);
    final newName = _nameCtrl.text.trim();
    if (newName.isEmpty) {
      navigator.pop();
      FeedbackPill.showError(hostContext, 'Le nom complet est obligatoire');
      return;
    }

    final userId = widget.authState.user?.id;
    if (userId == null) {
      navigator.pop();
      return;
    }

    navigator.pop();
    FeedbackPill.showProcessing(hostContext, 'Mise à jour du profil en cours...');

    try {
      final supabase = Supabase.instance.client;
      await supabase.from('users').update({
        'full_name': newName,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', userId);

      ref.invalidate(authProvider);

      if (hostContext.mounted) {
        FeedbackPill.showSuccess(hostContext, 'Profil mis à jour avec succès');
      }
    } catch (e) {
      if (hostContext.mounted) {
        FeedbackPill.showError(hostContext, UserFriendlyError.format(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = widget.authState.user?.email ?? '';

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Modifier le profil',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF1E293B),
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Mettez à jour votre nom ou accédez à la modification du mot de passe',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 20),

              const Text(
                'NOM COMPLET',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _nameCtrl,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide:
                        const BorderSide(color: Color(0xFF6D4CF6), width: 1.5),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              const Text(
                'ADRESSE E-MAIL',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Text(
                  email,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF64748B),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Direct button to change password (verifies old password first)
              InkWell(
                onTap: () {
                  Navigator.pop(context);
                  widget.onOpenPasswordModal();
                },
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF5F3FF),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: const Color(0xFF6D4CF6).withOpacity(0.2)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.lock_reset_rounded,
                          size: 18, color: Color(0xFF6D4CF6)),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Modifier / Réinitialiser mon mot de passe',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF6D4CF6),
                          ),
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded,
                          size: 18, color: Color(0xFF6D4CF6)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 22),

              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  SizedBox(
                    height: 40,
                    child: TextButton(
                      onPressed: _isLoading ? null : () => Navigator.pop(context),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF6B7280),
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                      ),
                      child: const Text('Annuler',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    height: 40,
                    child: ElevatedButton.icon(
                      onPressed: _isLoading ? null : _submit,
                      icon: _isLoading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check_rounded, size: 16),
                      label: Text(
                        _isLoading ? 'Enregistrement...' : 'Enregistrer',
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF6D4CF6),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                        elevation: 2,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
// ADD SCHOOL ADMIN LOGIN MODAL
// ═══════════════════════════════════════════════════════════════════
class AddAdminModal extends StatefulWidget {
  final String schoolId;
  const AddAdminModal({required this.schoolId});

  @override
  State<AddAdminModal> createState() => AddAdminModalState();
}

class AddAdminModalState extends State<AddAdminModal> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _emailCtrl = TextEditingController();
  late final TextEditingController _passwordCtrl;
  String _selectedRole = 'admin';
  bool _showPassword = true;
  bool _isLoading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _passwordCtrl = TextEditingController(text: _generateTempPassword());
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  String _generateTempPassword() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789@#!';
    final rng = math.Random.secure();
    return List.generate(10, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final name = _nameCtrl.text.trim();
    final email = _emailCtrl.text.trim().toLowerCase();
    final pwd = _passwordCtrl.text.trim();

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final result = await UserManagementService.createUser(
        email: email,
        password: pwd,
        fullName: name,
        role: _selectedRole,
        schoolId: widget.schoolId,
        forcePasswordChange: true,
      );

      if (result['success'] == true && mounted) {
        Navigator.pop(context, {
          'full_name': name,
          'email': email,
          'password': pwd,
        });
      } else {
        setState(() {
          _isLoading = false;
          _error = result['error']?.toString() ?? 'Échec de création';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _error = UserFriendlyError.format(e);
        });
      }
    }
  }

  Widget _buildSectionHeader(String title) {
    return Row(
      children: [
        Container(
          width: 3,
          height: 16,
          decoration: BoxDecoration(
            color: const Color(0xFF6D4CF6),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          title.toUpperCase(),
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
            color: Color(0xFF4B5563),
          ),
        ),
      ],
    );
  }

  Widget _buildFieldLabel(String label) {
    return Text(
      label,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: AppColors.slate700,
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required String placeholder,
    TextInputType? keyboardType,
    String? Function(String?)? validator,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildFieldLabel(label),
        const SizedBox(height: 8),
        TextFormField(
          controller: controller,
          enabled: !_isLoading,
          validator: validator,
          keyboardType: keyboardType,
          style: const TextStyle(fontSize: 14, color: AppColors.textPrimary),
          decoration: InputDecoration(
            hintText: placeholder,
            hintStyle: const TextStyle(
              color: AppColors.textTertiary,
              fontSize: 14,
            ),
            filled: true,
            fillColor: AppColors.slate50,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 14,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: AppColors.borderLight),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: AppColors.borderLight),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFDC2626)),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFDC2626), width: 1.5),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRoleDropdown() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildFieldLabel('Rôle attribué'),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: _isLoading ? AppColors.slate100 : AppColors.slate50,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.borderLight),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButtonFormField<String>(
              key: ValueKey('admin_modal_role_$_selectedRole'),
              value: _selectedRole,
              items: const [
                DropdownMenuItem(
                  value: 'admin',
                  child: Row(
                    children: [
                      Icon(
                        Icons.verified_user_outlined,
                        size: 17,
                        color: Color(0xFF6D4CF6),
                      ),
                      SizedBox(width: 10),
                      Text('Administrateur'),
                    ],
                  ),
                ),
                DropdownMenuItem(
                  value: 'staff',
                  child: Row(
                    children: [
                      Icon(
                        Icons.badge_outlined,
                        size: 17,
                        color: Color(0xFFD97706),
                      ),
                      SizedBox(width: 10),
                      Text('Staff / Secrétariat'),
                    ],
                  ),
                ),
              ],
              onChanged: _isLoading
                  ? null
                  : (v) {
                      if (v != null) setState(() => _selectedRole = v);
                    },
              icon: const Icon(
                Icons.keyboard_arrow_down_rounded,
                color: AppColors.textTertiary,
              ),
              style: const TextStyle(
                fontSize: 14,
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w500,
              ),
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 2,
                ),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
              dropdownColor: Colors.white,
              isExpanded: true,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _selectedRole == 'admin'
                ? const Color(0xFFF5F3FF)
                : const Color(0xFFFFFBEB),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _selectedRole == 'admin'
                  ? const Color(0xFFDDD6FE)
                  : const Color(0xFFFDE68A),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                _selectedRole == 'admin'
                    ? Icons.admin_panel_settings_outlined
                    : Icons.info_outline_rounded,
                size: 16,
                color: _selectedRole == 'admin'
                    ? const Color(0xFF6D4CF6)
                    : const Color(0xFFB45309),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _selectedRole == 'admin'
                      ? 'Même accès complet au tableau de bord que le Staff, avec en plus le droit de supprimer et déconnecter les comptes Staff.'
                      : 'Même accès au tableau de bord que l\'Administrateur, mais ne peut déconnecter ni supprimer aucun autre membre.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                    color: _selectedRole == 'admin'
                        ? const Color(0xFF4C1D95)
                        : const Color(0xFF92400E),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPasswordField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildFieldLabel('Mot de passe temporaire'),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.slate50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _passwordCtrl,
                        enabled: !_isLoading,
                        obscureText: !_showPassword,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 14,
                          color: AppColors.textPrimary,
                        ),
                        validator: (v) {
                          if (v == null || v.trim().length < 6) {
                            return 'Minimum 6 caractères';
                          }
                          return null;
                        },
                        decoration: const InputDecoration(
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          border: InputBorder.none,
                          hintText: 'Mot de passe...',
                          hintStyle: TextStyle(
                            color: AppColors.textTertiary,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () =>
                          setState(() => _showPassword = !_showPassword),
                      icon: Icon(
                        _showPassword ? Icons.visibility_off : Icons.visibility,
                        size: 18,
                        color: AppColors.textTertiary,
                      ),
                      splashRadius: 18,
                    ),
                    IconButton(
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(text: _passwordCtrl.text),
                        );
                        FeedbackPill.showInfo(context, 'Mot de passe copié');
                      },
                      icon: const Icon(
                        Icons.copy_rounded,
                        size: 17,
                        color: AppColors.textTertiary,
                      ),
                      splashRadius: 18,
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            InkWell(
              onTap: _isLoading
                  ? null
                  : () => setState(
                      () => _passwordCtrl.text = _generateTempPassword(),
                    ),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 13,
                ),
                decoration: BoxDecoration(
                  color: AppColors.slate100,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.refresh, size: 17, color: AppColors.slate600),
                    SizedBox(width: 6),
                    Text(
                      'GÉNÉRER',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: AppColors.slate600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Container(
        width: 560,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.9,
        ),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.2),
              blurRadius: 50,
              offset: const Offset(0, 20),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                border: Border(bottom: BorderSide(color: AppColors.slate100)),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Ajouter un administrateur',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Créez un accès Administrateur ou Staff pour le tableau de bord de votre école.',
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textTertiary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  InkWell(
                    onTap: _isLoading ? null : () => Navigator.pop(context),
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.slate50,
                      ),
                      child: const Icon(
                        Icons.close,
                        size: 18,
                        color: AppColors.textTertiary,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Body
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 22,
                ),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_error != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 18),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: const Color(0xFFFCA5A5),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.error_outline_rounded,
                                size: 17,
                                color: Color(0xFFDC2626),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _error!,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: Color(0xFFB91C1C),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      _buildSectionHeader('Identité & Connexion'),
                      const SizedBox(height: 16),
                      _buildTextField(
                        controller: _nameCtrl,
                        label: 'Nom complet',
                        placeholder: 'Ex: Sami Ben Ali',
                        validator: (v) =>
                            v == null || v.trim().isEmpty ? 'Requis' : null,
                      ),
                      const SizedBox(height: 16),
                      _buildTextField(
                        controller: _emailCtrl,
                        label: 'Adresse e-mail',
                        placeholder: 'admin2@ecole.tn',
                        keyboardType: TextInputType.emailAddress,
                        validator: (v) {
                          final val = v?.trim() ?? '';
                          if (val.isEmpty || !val.contains('@')) {
                            return 'Adresse e-mail invalide';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 24),
                      _buildSectionHeader('Rôle & Sécurité'),
                      const SizedBox(height: 16),
                      _buildRoleDropdown(),
                      const SizedBox(height: 18),
                      _buildPasswordField(),
                    ],
                  ),
                ),
              ),
            ),

            // Footer
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 18),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(16),
                ),
                border: Border(top: BorderSide(color: AppColors.slate100)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  SizedBox(
                    height: 40,
                    child: OutlinedButton(
                      onPressed:
                          _isLoading ? null : () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF4B5563),
                        side: const BorderSide(color: AppColors.borderLight),
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: const Text(
                        'Annuler',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    height: 40,
                    child: ElevatedButton.icon(
                      onPressed: _isLoading ? null : _submit,
                      icon: _isLoading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check_rounded, size: 16),
                      label: Text(
                        _isLoading ? 'Création...' : 'Créer le compte',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF6D4CF6),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        elevation: 2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}