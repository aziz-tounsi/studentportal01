import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/school_context.dart';
import '../../../core/config/supabase_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_messages.dart';
import '../../../core/utils/niveau_helper.dart';
import '../../../core/utils/pagination_helper.dart';
import '../../../core/utils/professor_tag_formatter.dart';
import '../../../data/services/user_management_service.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/admin_sidebar.dart';
import '../../widgets/ios_loader.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/skeleton_loader.dart';
import '../../widgets/admin_sort_dropdown.dart';
import '../../providers/undo_redo_provider.dart';
import '../../widgets/undo_redo_toolbar_buttons.dart';
import '../../widgets/feedback_pill.dart';
import '../../widgets/modern_animated_switch.dart';
import '../../widgets/entity_bulk_import_views.dart';


// ── Speciality Color Helper ───────────────────────────────────────────────

Color _specialityColor(String? name) {
  if (name == null || name.trim().isEmpty) return const Color(0xFF655DD5);
  final s = name.trim().toLowerCase();

  if (s.contains('math')) return const Color(0xFF2563EB); // Blue
  if (s.contains('phys') || s.contains('chim')) return const Color(0xFFDC2626); // Red
  if (s.contains('svt') || s.contains('biol') || s.contains('vie') || s.contains('sc. nat')) return const Color(0xFF059669); // Emerald
  if (s.contains('arab') || s == 'ar') return const Color(0xFF0891B2); // Cyan
  if (s.contains('fran') || s == 'fr') return const Color(0xFF7C3AED); // Purple
  if (s.contains('angl') || s.contains('eng') || s == 'en' || s == 'ang') return const Color(0xFFDB2777); // Pink
  if (s.contains('hist') || s.contains('géo') || s.contains('geo') || s == 'hg') return const Color(0xFFD97706); // Amber
  if (s.contains('philo')) return const Color(0xFF4F46E5); // Indigo
  if (s.contains('info') || s.contains('tic') || s.contains('prog') || s.contains('syst') || s.contains('réseau')) return const Color(0xFF0284C7); // Sky
  if (s.contains('sport') || s.contains('eps')) return const Color(0xFF10B981); // Green
  if (s.contains('esp') || s.contains('span')) return const Color(0xFFE11D48); // Crimson
  if (s.contains('all') || s.contains('germ')) return const Color(0xFFB45309); // Dark Amber
  if (s.contains('ita')) return const Color(0xFF047857); // Forest Green
  if (s.contains('tech') || s.contains('méc') || s.contains('élec')) return const Color(0xFF6D28D9); // Violet
  if (s.contains('éco') || s.contains('eco') || s.contains('gest') || s.contains('compt')) return const Color(0xFFEA580C); // Orange
  if (s.contains('mus') || s.contains('art') || s.contains('dess')) return const Color(0xFFBE185D); // Berry
  if (s.contains('islam') || s.contains('pens') || s.contains('relig') || s.contains('pens_is')) return const Color(0xFF9333EA); // Purple-violet

  final hue = (s.hashCode % 360).abs().toDouble();
  return HSLColor.fromAHSL(1.0, hue, 0.65, 0.45).toColor();
}

// ── Provider ───────────────────────────────────────────────────────────────

class ProfessorsNotifier extends AsyncNotifier<List<Map<String, dynamic>>> {
  @override
  Future<List<Map<String, dynamic>>> build() async {
    final tenant = ref.watch(authTenantProvider);
    if (!tenant.isAuthenticated || tenant.schoolId == null) {
      return [];
    }
    return _load(tenant.schoolId);
  }

  Future<List<Map<String, dynamic>>> _load([String? explicitSchoolId]) async {
    final supabase = Supabase.instance.client;
    final schoolId =
        explicitSchoolId ?? await SchoolContext.resolveSchoolIdNullable(supabase, ref);
    if (schoolId == null || schoolId.isEmpty) {
      return [];
    }

    final response = await supabase
        .from('users')
        .select('id, full_name, email, phone, photo_url, role, is_active, visible_in_student_app, created_at, gender, school_id')
        .eq('role', 'teacher')
        .eq('school_id', schoolId)
        .order('full_name', ascending: true);

    final professors = List<Map<String, dynamic>>.from(response as List);

    // Fetch teacher assignments with subjects, classes, and niveaux
    final teacherIds = professors.map((p) => p['id'] as String).toList();
    if (teacherIds.isNotEmpty) {
      try {
        final assignmentsResp = await supabase
            .from('teacher_assignments')
            .select(
              'teacher_id, subject_id, niveau_id, class_id, '
              'subjects(name, code), '
              'classes(name, short_name, niveaux(code, name)), '
              'niveaux(code, name)',
            )
            .eq('school_id', schoolId)
            .inFilter('teacher_id', teacherIds)
            .eq('is_active', true);

        // Group subjects (with codes), classes (with shortcuts), and niveaux by teacher_id
        final Map<String, Set<String>> teacherSubjects = {};
        final Map<String, Map<String, String>> teacherSubjectCodes = {};
        final Map<String, Map<String, String>> teacherClasses = {};
        final Map<String, Map<String, String>> teacherNiveaux = {};
        for (final a in assignmentsResp as List) {
          final teacherId = a['teacher_id'] as String?;
          final subjMap = a['subjects'] as Map?;
          final subjectName = (subjMap?['name'] as String?)?.trim();
          final subjectCode = (subjMap?['code'] as String?)?.trim();
          final classMap = a['classes'] as Map?;
          final className = (classMap?['name'] as String?)?.trim();
          final classShortName = (classMap?['short_name'] as String?)?.trim();
          final directNiveau = a['niveaux'] as Map?;
          final classNiveau = classMap?['niveaux'] as Map?;
          final niveauCode = ((directNiveau?['code'] as String?) ??
                  (classNiveau?['code'] as String?))
              ?.trim();
          final niveauName = ((directNiveau?['name'] as String?) ??
                  (classNiveau?['name'] as String?))
              ?.trim();
          final niveauKey =
              (niveauCode != null && niveauCode.isNotEmpty) ? niveauCode : niveauName;
          if (teacherId != null) {
            if (subjectName != null && subjectName.isNotEmpty) {
              teacherSubjects.putIfAbsent(teacherId, () => {}).add(subjectName);
              if (subjectCode != null && subjectCode.isNotEmpty) {
                teacherSubjectCodes.putIfAbsent(teacherId, () => {})[subjectName] =
                    subjectCode;
              }
            }
            if (className != null && className.isNotEmpty) {
              teacherClasses.putIfAbsent(teacherId, () => {})[className] =
                  shortenProfessorClassLabel(
                    className,
                    shortName: classShortName,
                  );
            }
            if (niveauKey != null && niveauKey.isNotEmpty) {
              teacherNiveaux.putIfAbsent(teacherId, () => {})[niveauKey] =
                  (niveauName != null && niveauName.isNotEmpty)
                      ? niveauName
                      : niveauKey;
            }
          }
        }

        for (final prof in professors) {
          final id = prof['id'] as String;
          final subjects = (teacherSubjects[id]?.toList() ?? <String>[])..sort();
          final classMap = teacherClasses[id] ?? const <String, String>{};
          final classes = classMap.keys.toList()..sort();
          final classShortcuts = classes.map((c) => classMap[c] ?? c).toList();
          final niveauxMap = teacherNiveaux[id] ?? const <String, String>{};
          final niveauxKeys = niveauxMap.keys.toList()
            ..sort((a, b) {
              final orderA = getNiveauSortOrder(niveauxMap[a] ?? a);
              final orderB = getNiveauSortOrder(niveauxMap[b] ?? b);
              if (orderA != orderB) return orderA.compareTo(orderB);
              return a.compareTo(b);
            });
          prof['speciality'] = subjects.isNotEmpty ? subjects.join(', ') : null;
          prof['all_subjects'] = subjects;
          prof['subject_codes'] = teacherSubjectCodes[id] ?? const <String, String>{};
          prof['classes'] = classes;
          prof['class_shortcuts'] = classShortcuts;
          prof['niveaux'] = niveauxKeys;
          prof['niveau_names'] = niveauxMap;
        }
      } catch (_) {
        for (final prof in professors) {
          prof['speciality'] = null;
          prof['all_subjects'] = <String>[];
          prof['subject_codes'] = const <String, String>{};
          prof['classes'] = <String>[];
          prof['class_shortcuts'] = <String>[];
          prof['niveaux'] = <String>[];
          prof['niveau_names'] = const <String, String>{};
        }
      }
    }

    return professors;
  }

  Future<void> refresh({bool showLoading = false}) async {
    if (showLoading) state = const AsyncValue.loading();
    state = AsyncValue.data(await _load());
  }

  Future<bool> toggleArchive(List<String> userIds, bool isActive) async {
    final previous = state.value;
    final idSet = userIds.toSet();
    if (state.value != null) {
      state = AsyncValue.data(
        state.value!.map((p) {
          if (idSet.contains(p['id'])) {
            final copy = Map<String, dynamic>.from(p);
            copy['is_active'] = isActive;
            return copy;
          }
          return p;
        }).toList(),
      );
    }
    try {
      final success = await UserManagementService.toggleArchive(userIds: userIds, isActive: isActive);
      await refresh(showLoading: false);
      return success;
    } catch (e) {
      if (previous != null) state = AsyncValue.data(previous);
      return false;
    }
  }

  Future<bool> setStudentVisibility(
    List<String> userIds,
    bool visibleInStudentApp,
  ) async {
    final previous = state.value;
    final idSet = userIds.toSet();
    if (state.value != null) {
      state = AsyncValue.data(
        state.value!.map((p) {
          if (idSet.contains(p['id'])) {
            final copy = Map<String, dynamic>.from(p);
            copy['visible_in_student_app'] = visibleInStudentApp;
            return copy;
          }
          return p;
        }).toList(),
      );
    }
    try {
      final success = await UserManagementService.setTeacherVisibility(
        userIds: userIds,
        visibleInStudentApp: visibleInStudentApp,
      );
      if (!success && previous != null) {
        state = AsyncValue.data(previous);
        return false;
      }
      await refresh(showLoading: false);
      return success;
    } catch (e) {
      if (previous != null) state = AsyncValue.data(previous);
      return false;
    }
  }

  Future<bool> delete(String id) async {
    final previous = state.value;
    if (state.value != null) {
      state = AsyncValue.data(state.value!.where((p) => p['id'] != id).toList());
    }
    try {
      final success = await UserManagementService.deleteUser(id);
      await refresh(showLoading: false);
      return success;
    } catch (e) {
      if (previous != null) state = AsyncValue.data(previous);
      return false;
    }
  }

  Future<bool> bulkDelete(List<String> ids) async {
    final previous = state.value;
    final idSet = ids.toSet();
    if (state.value != null) {
      state = AsyncValue.data(state.value!.where((p) => !idSet.contains(p['id'])).toList());
    }
    try {
      await UserManagementService.bulkDeleteUsers(ids);
      await refresh(showLoading: false);
      return true;
    } catch (e) {
      if (previous != null) state = AsyncValue.data(previous);
      return false;
    }
  }
}

final professorsProvider = AsyncNotifierProvider<ProfessorsNotifier, List<Map<String, dynamic>>>(
  ProfessorsNotifier.new,
);

final _subjectsProvider = FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final tenant = ref.watch(authTenantProvider);
  final supabase = Supabase.instance.client;
  final schoolId =
      tenant.schoolId ?? await SchoolContext.resolveSchoolIdNullable(supabase, ref);
  if (schoolId == null || schoolId.isEmpty) return [];

  final response = await supabase
      .from('subjects')
      .select('id, name, code')
      .eq('is_active', true)
      .eq('school_id', schoolId)
      .order('name', ascending: true);
  return List<Map<String, dynamic>>.from(response as List);
});

// ── Screen ─────────────────────────────────────────────────────────────────

class ProfessorsScreen extends ConsumerStatefulWidget {
  const ProfessorsScreen({super.key});

  @override
  ConsumerState<ProfessorsScreen> createState() => _ProfessorsScreenState();
}

class _ProfessorsScreenState extends ConsumerState<ProfessorsScreen> {
  String _searchQuery = '';
  String? _statusFilter; // null = tous, 'active', 'archived'
  String _genderFilter = 'all';
  String _specialityFilter = 'all';
  String _visibilityFilter = 'all'; // 'all', 'visible', 'hidden'
  String _sortKey = 'name_asc';
  final _searchController = TextEditingController();
  bool _showFilterDrawer = false;
  bool _showBulkImport = false;

  // Bulk selection
  final Set<String> _selectedProfIds = {};

  // Pagination
  int _currentPage = 1;
  int _itemsPerPage = 20;

  bool get _hasActiveFilters =>
      _statusFilter != null ||
      _genderFilter != 'all' ||
      _specialityFilter != 'all' ||
      _visibilityFilter != 'all';

  void _toggleFilters() => setState(() => _showFilterDrawer = !_showFilterDrawer);

  void _resetFilters() => setState(() {
    _statusFilter = null;
    _genderFilter = 'all';
    _specialityFilter = 'all';
    _visibilityFilter = 'all';
    _sortKey = 'name_asc';
    _currentPage = 1;
  });

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _handleUndo() async {
    final notifier = ref.read(undoRedoProvider.notifier);
    if (!ref.read(undoRedoProvider).canUndo('professors')) return;
    try {
      final desc = await notifier.undo('professors');
      if (mounted && desc != null) {
        FeedbackPill.showUndo(context, message: 'Action annulée : $desc');
      }
    } catch (e) {
      if (mounted) {
        FeedbackPill.showError(context, 'Impossible d\'annuler : $e');
      }
    }
  }

  Future<void> _handleRedo() async {
    final notifier = ref.read(undoRedoProvider.notifier);
    if (!ref.read(undoRedoProvider).canRedo('professors')) return;
    try {
      final desc = await notifier.redo('professors');
      if (mounted && desc != null) {
        FeedbackPill.show(context, message: 'Action rétablie : $desc', type: FeedbackPillType.info);
      }
    } catch (e) {
      if (mounted) {
        FeedbackPill.showError(context, 'Impossible de rétablir : $e');
      }
    }
  }

  List<Map<String, dynamic>> _applyFilters(List<Map<String, dynamic>> professors) {
    final filtered = professors.where((p) {
      final name = (p['full_name'] as String? ?? '').toLowerCase();
      final email = (p['email'] as String? ?? '').toLowerCase();
      final query = _searchQuery.toLowerCase();
      final matchesSearch = query.isEmpty || name.contains(query) || email.contains(query);

      final isActive = p['is_active'] == true;
      final matchesStatus = _statusFilter == null ||
          (_statusFilter == 'active' && isActive) ||
          (_statusFilter == 'archived' && !isActive);

      final gender = (p['gender'] as String? ?? '').toLowerCase();
      final matchesGender = _genderFilter == 'all' ||
          (_genderFilter == 'male' && (gender == 'm' || gender == 'male')) ||
          (_genderFilter == 'female' && (gender == 'f' || gender == 'female'));

      final speciality = (p['speciality'] as String? ?? '').toLowerCase();
      final allSubjects = (p['all_subjects'] as List<String>? ?? []).map((s) => s.toLowerCase()).toList();
      final matchesSpeciality = _specialityFilter == 'all' ||
          speciality == _specialityFilter.toLowerCase() ||
          allSubjects.contains(_specialityFilter.toLowerCase());

      final isVisibleInApp = p['visible_in_student_app'] != false;
      final matchesVisibility = _visibilityFilter == 'all' ||
          (_visibilityFilter == 'visible' && isVisibleInApp) ||
          (_visibilityFilter == 'hidden' && !isVisibleInApp);

      return matchesSearch && matchesStatus && matchesGender && matchesSpeciality && matchesVisibility;
    }).toList();

    filtered.sort((a, b) {
      switch (_sortKey) {
        case 'date_desc':
          final da = DateTime.tryParse(a['created_at']?.toString() ?? '') ?? DateTime(1970);
          final db = DateTime.tryParse(b['created_at']?.toString() ?? '') ?? DateTime(1970);
          return db.compareTo(da);
        case 'date_asc':
          final da = DateTime.tryParse(a['created_at']?.toString() ?? '') ?? DateTime(1970);
          final db = DateTime.tryParse(b['created_at']?.toString() ?? '') ?? DateTime(1970);
          return da.compareTo(db);
        case 'name_desc':
          final na = (a['full_name'] as String? ?? '').toLowerCase();
          final nb = (b['full_name'] as String? ?? '').toLowerCase();
          return nb.compareTo(na);
        case 'speciality_asc':
          final sa = (a['speciality'] as String? ?? '').toLowerCase();
          final sb = (b['speciality'] as String? ?? '').toLowerCase();
          if (sa.isEmpty && sb.isNotEmpty) return 1;
          if (sa.isNotEmpty && sb.isEmpty) return -1;
          return sa.compareTo(sb);
        case 'status_active':
          final aa = a['is_active'] == true ? 0 : 1;
          final ab = b['is_active'] == true ? 0 : 1;
          if (aa != ab) return aa.compareTo(ab);
          final na = (a['full_name'] as String? ?? '').toLowerCase();
          final nb = (b['full_name'] as String? ?? '').toLowerCase();
          return na.compareTo(nb);
        case 'name_asc':
        default:
          final na = (a['full_name'] as String? ?? '').toLowerCase();
          final nb = (b['full_name'] as String? ?? '').toLowerCase();
          return na.compareTo(nb);
      }
    });

    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final professorsAsync = ref.watch(professorsProvider);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () => _handleUndo(),
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): () => _handleUndo(),
        const SingleActivator(LogicalKeyboardKey.keyY, control: true): () => _handleRedo(),
        const SingleActivator(LogicalKeyboardKey.keyY, meta: true): () => _handleRedo(),
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): () => _handleRedo(),
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true): () => _handleRedo(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: AppColors.background,
          body: Stack(
        children: [
          Row(
            children: [
              const AdminSidebar(currentRoute: '/professors'),
              Expanded(
                child: _showBulkImport
                    ? TeachersBulkImportView(
                        onBack: () {
                          ref.invalidate(professorsProvider);
                          setState(() => _showBulkImport = false);
                        },
                      )
                    : Column(
                  children: [
                    _buildHeader(context, professorsAsync),
                    _buildStatusFilterBar(context, professorsAsync),
                    Expanded(
                      child: professorsAsync.when(
                        loading: () => const ProfessorsSkeletonLoader(),
                        error: (e, _) => Center(
                          child: Container(
                            padding: const EdgeInsets.all(36),
                            margin: const EdgeInsets.all(24),
                            decoration: BoxDecoration(
                              color: AppColors.errorSoft,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: AppColors.error.withOpacity(0.2)),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.error_outline_rounded, size: 36, color: AppColors.error),
                                const SizedBox(height: 12),
                                Text(
                                  UserFriendlyError.format(
                                    e,
                                    fallback: 'Unable to load professors right now. Please try again.',
                                  ),
                                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
                                ),
                                const SizedBox(height: 16),
                                ElevatedButton.icon(
                                  onPressed: () => ref.invalidate(professorsProvider),
                                  icon: const Icon(Icons.refresh_rounded, size: 18),
                                  label: const Text('Réessayer'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppColors.primary,
                                    foregroundColor: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        data: (professors) {
                          final filtered = _applyFilters(professors);
                          final pageItems = paginateItems(
                            filtered,
                            page: _currentPage,
                            perPage: _itemsPerPage,
                          ).items;
                          return Container(
                            color: const Color(0xFFF8FAFC),
                            padding: const EdgeInsets.all(24),
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: AppColors.border.withOpacity(0.5)),
                                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.02), blurRadius: 6, offset: const Offset(0, 2))],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(16),
                                child: Column(
                                  children: [
                                    Expanded(child: _buildTable(context, pageItems)),
                                    _buildPagination(filtered.length),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          // Floating selection bar
          if (_selectedProfIds.isNotEmpty && !_showBulkImport)
            Positioned(
              bottom: 24,
              left: 0,
              right: 0,
              child: Center(child: _buildFloatingSelectionBar(context)),
            ),
          // ── Filter drawer overlay ──
          if (_showFilterDrawer && !_showBulkImport) ...[
            Positioned.fill(
              child: GestureDetector(
                onTap: _toggleFilters,
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                  child: Container(color: Colors.black.withOpacity(0.28)),
                ),
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: 370,
              child: _buildFilterDrawer(context, professorsAsync),
            ),
          ],
        ],
      ),
    ),
  ),
);
  }

  // ── Header (matching users page layout) ─────────────────────────────────

  Widget _buildHeader(BuildContext context, AsyncValue<List<Map<String, dynamic>>> professorsAsync) {
    final total = professorsAsync.whenOrNull(data: (p) => p.length) ?? 0;
    final activeCount = professorsAsync.whenOrNull(data: (p) => p.where((u) => u['is_active'] == true).length) ?? 0;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE9EAF2))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Title — no icon
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Professeurs',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF111827),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '$total professeurs • $activeCount actifs',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade500),
              ),
            ],
          ),
          const Spacer(),
          // Search bar — width 320, height 40 (same as users)
          SizedBox(
            width: 320,
            height: 40,
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() {
                _searchQuery = v;
                _currentPage = 1;
              }),
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Rechercher...',
                hintStyle: TextStyle(color: AppColors.textTertiary, fontSize: 13),
                prefixIcon: Icon(Icons.search, size: 18, color: AppColors.textTertiary),
                suffixIcon: _searchQuery.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.slate50,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Text('⌘K', style: TextStyle(fontSize: 10, color: AppColors.textTertiary, fontFamily: 'monospace')),
                        ),
                      )
                    : IconButton(
                        icon: const Icon(Icons.clear, size: 16),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {
                            _searchQuery = '';
                            _currentPage = 1;
                          });
                        },
                      ),
                filled: true,
                fillColor: AppColors.slate50,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.primary.withOpacity(0.4), width: 1.5),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          AdminSortDropdown<String>(
            selectedValue: _sortKey,
            options: const [
              SortOption(value: 'name_asc', label: 'Nom: A → Z', icon: Icons.sort_by_alpha_rounded),
              SortOption(value: 'name_desc', label: 'Nom: Z → A', icon: Icons.sort_by_alpha_rounded),
              SortOption(value: 'date_desc', label: 'Date: Plus récent', icon: Icons.schedule_rounded),
              SortOption(value: 'date_asc', label: 'Date: Plus ancien', icon: Icons.history_rounded),
              SortOption(value: 'speciality_asc', label: 'Spécialité: A → Z', icon: Icons.school_outlined),
              SortOption(value: 'status_active', label: 'Statut: Actifs d\'abord', icon: Icons.verified_user_outlined),
            ],
            onSelected: (val) {
              setState(() {
                _sortKey = val;
                _currentPage = 1;
              });
            },
          ),
          const SizedBox(width: 8),
          // Filter button — same as users
          IconButton(
            icon: const Icon(Icons.filter_list_rounded, size: 20),
            tooltip: 'Filtres',
            onPressed: _toggleFilters,
            color: (_showFilterDrawer || _hasActiveFilters) ? AppColors.primary : AppColors.textTertiary,
            style: IconButton.styleFrom(
              backgroundColor: (_showFilterDrawer || _hasActiveFilters) ? AppColors.primarySoft : Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: BorderSide(color: (_showFilterDrawer || _hasActiveFilters) ? AppColors.primary.withOpacity(0.2) : Colors.transparent),
              ),
            ),
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          ),
          const SizedBox(width: 8),
          const UndoRedoToolbarButtons(scope: 'professors'),
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.file_download_outlined, size: 20),
            tooltip: 'Import en masse',
            onPressed: () => setState(() {
              _showBulkImport = true;
              _showFilterDrawer = false;
              _selectedProfIds.clear();
            }),
            color: AppColors.textTertiary,
            style: IconButton.styleFrom(
              backgroundColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          ),
          const SizedBox(width: 16),
          // Ajouter button — same as users
          SizedBox(
            height: 40,
            child: ElevatedButton.icon(
              onPressed: () => _showAddProfessorDialog(context),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Ajouter', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6D4CF6),
                foregroundColor: Colors.white,
                elevation: 2,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                shadowColor: const Color(0xFF6D4CF6).withOpacity(0.3),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Status Filter Bar (Tous / Actifs / Archivés) ────────────────────────
  Widget _buildStatusFilterBar(BuildContext context, AsyncValue<List<Map<String, dynamic>>> professorsAsync) {
    final allProfs = professorsAsync.whenOrNull(data: (p) => p) ?? [];
    final isLoading = professorsAsync.isLoading;
    final totalCount = allProfs.length;
    final activeCount = allProfs.where((p) => p['is_active'] == true).length;
    final inactiveCount = allProfs.where((p) => p['is_active'] != true).length;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppColors.border.withOpacity(0.5))),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.slate100.withOpacity(0.8),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              children: [
                _buildStatusChip('Tous', totalCount, _statusFilter == null, () => setState(() { _statusFilter = null; _currentPage = 1; }), isLoading: isLoading),
                _buildStatusChip('Actifs', activeCount, _statusFilter == 'active', () => setState(() { _statusFilter = 'active'; _currentPage = 1; }), isLoading: isLoading),
                _buildStatusChip('Inactifs', inactiveCount, _statusFilter == 'archived', () => setState(() { _statusFilter = 'archived'; _currentPage = 1; }), isLoading: isLoading),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusChip(String label, int count, bool isActive, VoidCallback onTap, {bool isLoading = false}) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
          decoration: BoxDecoration(
            color: isActive ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
            boxShadow: isActive ? [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 4, offset: const Offset(0, 1))] : null,
          ),
          child: Row(
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                  color: isActive ? AppColors.textPrimary : AppColors.textTertiary,
                ),
              ),
              const SizedBox(width: 6),
              if (isLoading)
                const SkeletonBox(width: 14, height: 12, borderRadius: 3)
              else
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w400,
                    color: isActive ? AppColors.textSecondary : AppColors.textTertiary.withOpacity(0.6),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Filter Drawer (sidebar, matching users page) ──────────────────────────

  Widget _buildFilterDrawer(BuildContext context, AsyncValue<List<Map<String, dynamic>>> professorsAsync) {
    return Material(
      elevation: 16,
      color: Colors.white,
      child: SizedBox(
        width: 370,
        height: double.infinity,
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: AppColors.border.withOpacity(0.5))),
              ),
              child: Row(
                children: [
                  const Text('Filtres', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: _toggleFilters,
                    color: AppColors.textTertiary,
                  ),
                ],
              ),
            ),
            // Content
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Status
                    _buildDrawerFilterLabel('STATUT'),
                    const SizedBox(height: 8),
                    _buildDrawerDropdown<String>(
                      value: _statusFilter,
                      items: const [
                        DropdownMenuItem(value: null, child: Text('Tous')),
                        DropdownMenuItem(value: 'active', child: Text('Actifs')),
                        DropdownMenuItem(value: 'archived', child: Text('Inactifs')),
                      ],
                      onChanged: (v) => setState(() {
                        _statusFilter = v;
                        _currentPage = 1;
                      }),
                    ),
                    const SizedBox(height: 20),
                    // Genre
                    _buildDrawerFilterLabel('GENRE'),
                    const SizedBox(height: 8),
                    _buildDrawerDropdown<String>(
                      value: _genderFilter,
                      items: const [
                        DropdownMenuItem(value: 'all', child: Text('Tous')),
                        DropdownMenuItem(value: 'male', child: Text('Hommes')),
                        DropdownMenuItem(value: 'female', child: Text('Femmes')),
                      ],
                      onChanged: (v) => setState(() {
                        _genderFilter = v ?? 'all';
                        _currentPage = 1;
                      }),
                    ),
                    const SizedBox(height: 20),
                    // Specialité
                    _buildDrawerFilterLabel('SPÉCIALITÉ'),
                    const SizedBox(height: 8),
                    _buildSpecialityDropdown(professorsAsync),
                    const SizedBox(height: 20),
                    // Visibilité App Élève
                    _buildDrawerFilterLabel('VISIBILITÉ APP ÉLÈVE'),
                    const SizedBox(height: 8),
                    _buildDrawerDropdown<String>(
                      value: _visibilityFilter,
                      items: const [
                        DropdownMenuItem(value: 'all', child: Text('Tous')),
                        DropdownMenuItem(value: 'visible', child: Text('Visibles sur l\'app')),
                        DropdownMenuItem(value: 'hidden', child: Text('Masqués sur l\'app')),
                      ],
                      onChanged: (v) => setState(() {
                        _visibilityFilter = v ?? 'all';
                        _currentPage = 1;
                      }),
                    ),
                  ],
                ),
              ),
            ),
            // Footer — exact users page style
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              decoration: const BoxDecoration(
                color: Color(0xFFFAFAFB),
                border: Border(top: BorderSide(color: Color(0xFFE5E7EB))),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton(
                        onPressed: _resetFilters,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF374151),
                          backgroundColor: Colors.white,
                          side: const BorderSide(color: Color(0xFFD1D5DB)),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          elevation: 0,
                        ),
                        child: const Text('Réinitialiser', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Container(
                      height: 48,
                      decoration: BoxDecoration(
                        color: const Color(0xFF6D4CF6),
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF6D4CF6).withOpacity(0.3),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () => setState(() => _showFilterDrawer = false),
                          borderRadius: BorderRadius.circular(12),
                          child: const Center(
                            child: Text(
                              'Appliquer',
                              style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                            ),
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
      ),
    );
  }

  Widget _buildSpecialityDropdown(AsyncValue<List<Map<String, dynamic>>> professorsAsync) {
    // Extract unique specialities from all professors
    final allSpecialities = <String>{};
    professorsAsync.whenOrNull(data: (professors) {
      for (final prof in professors) {
        final subjects = prof['all_subjects'] as List<String>? ?? [];
        allSpecialities.addAll(subjects);
      }
    });
    final sortedSpecialities = allSpecialities.toList()..sort();

    return _buildDrawerDropdown<String>(
      value: _specialityFilter == 'all' ? 'all' : (_specialityFilter),
      items: [
        const DropdownMenuItem(value: 'all', child: Text('Toutes')),
        ...sortedSpecialities.map((s) => DropdownMenuItem(value: s, child: Text(s))),
      ],
      onChanged: (v) => setState(() {
        _specialityFilter = v ?? 'all';
        _currentPage = 1;
      }),
    );
  }

  PopupMenuItem<String> _buildProfPopupItem(String value, IconData icon, String label, Color color) {
    return PopupMenuItem(
      value: value,
      height: 40,
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 12),
          Text(label, style: TextStyle(fontSize: 13, color: value == 'delete' ? AppColors.error : AppColors.textPrimary, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }

  void _handleProfessorAction(String action, Map<String, dynamic> prof) {
    final id = prof['id'] as String? ?? '';
    switch (action) {
      case 'view':
        if (id.isNotEmpty) context.push('/teachers/$id');
        break;
      case 'hide_in_app':
        _toggleStudentVisibility(prof, false);
        break;
      case 'show_in_app':
        _toggleStudentVisibility(prof, true);
        break;
      case 'archive':
        _confirmArchiveProfessor(context, prof);
        break;
      case 'unarchive':
        _confirmUnarchiveProfessor(context, prof);
        break;
      case 'delete':
        _confirmDeleteProfessor(context, prof);
        break;
    }
  }

  Future<void> _toggleStudentVisibility(
    Map<String, dynamic> prof,
    bool visibleInApp,
  ) async {
    final id = prof['id'] as String? ?? '';
    final name = prof['full_name'] as String? ?? 'N/A';
    if (id.isEmpty) return;

    final success = await ref
        .read(professorsProvider.notifier)
        .setStudentVisibility([id], visibleInApp);
    if (!mounted) return;
    if (!success) {
      FeedbackPill.showError(
        context,
        'Impossible de modifier la visibilité de "$name"',
      );
      return;
    }

    ref.read(undoRedoProvider.notifier).recordAction(
      AppAction(
        scope: 'professors',
        title: visibleInApp
            ? 'Affichage app élève'
            : 'Masquage app élève',
        description: visibleInApp
            ? '$name visible dans l\'application élève'
            : '$name masqué dans l\'application élève',
        undo: (r) async {
          await r
              .read(professorsProvider.notifier)
              .setStudentVisibility([id], !visibleInApp);
        },
        redo: (r) async {
          await r
              .read(professorsProvider.notifier)
              .setStudentVisibility([id], visibleInApp);
        },
      ),
    );

    FeedbackPill.showSuccess(
      context,
      visibleInApp
          ? '"$name" visible dans l\'application élève'
          : '"$name" masqué dans l\'application élève',
    );
  }

  Future<void> _bulkSetStudentVisibility(
    BuildContext context,
    bool visibleInApp,
  ) async {
    final ids = _selectedProfIds.toList();
    if (ids.isEmpty) return;

    final allProfs = ref.read(professorsProvider).value ?? [];
    final selectedProfs =
        allProfs.where((p) => _selectedProfIds.contains(p['id'])).toList();
    final previousTrueIds = selectedProfs
        .where((p) => p['visible_in_student_app'] != false)
        .map((p) => p['id'] as String)
        .toList();
    final previousFalseIds = selectedProfs
        .where((p) => p['visible_in_student_app'] == false)
        .map((p) => p['id'] as String)
        .toList();

    final count = ids.length;
    setState(() => _selectedProfIds.clear());

    final success = await ref
        .read(professorsProvider.notifier)
        .setStudentVisibility(ids, visibleInApp);
    if (!mounted) return;

    if (!success) {
      FeedbackPill.showError(
        context,
        'Impossible de modifier la visibilité des enseignants sélectionnés',
      );
      return;
    }

    ref.read(undoRedoProvider.notifier).recordAction(
      AppAction(
        scope: 'professors',
        title: visibleInApp
            ? 'Affichage app élève en masse'
            : 'Masquage app élève en masse',
        description:
            '$count professeur${count > 1 ? 's' : ''} ${visibleInApp ? 'affiché(s)' : 'masqué(s)'} sur l\'app élève',
        undo: (r) async {
          final notifier = r.read(professorsProvider.notifier);
          if (previousTrueIds.isNotEmpty) {
            await notifier.setStudentVisibility(previousTrueIds, true);
          }
          if (previousFalseIds.isNotEmpty) {
            await notifier.setStudentVisibility(previousFalseIds, false);
          }
        },
        redo: (r) async {
          await r
              .read(professorsProvider.notifier)
              .setStudentVisibility(ids, visibleInApp);
        },
      ),
    );

    FeedbackPill.showSuccess(
      context,
      '$count professeur${count > 1 ? 's' : ''} ${visibleInApp ? 'visible(s)' : 'masqué(s)'} dans l\'app élève',
    );
  }

  void _confirmArchiveProfessor(BuildContext context, Map<String, dynamic> prof) {
    final name = prof['full_name'] as String? ?? 'N/A';
    final id = prof['id'] as String? ?? '';
    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.08),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Row(
            children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(color: AppColors.warningSoft, borderRadius: BorderRadius.circular(8)),
                child: const Icon(Icons.pause_circle_outline_rounded, color: AppColors.warning, size: 18),
              ),
              const SizedBox(width: 12),
              const Text('Désactiver ce professeur ?', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(color: const Color(0xFFE2E8F0), width: 1.5),
                ),
                child: Row(
                  children: [
                    UserAvatar(
                      name: name,
                      photoUrl: prof['photo_url'] as String?,
                      radius: 18,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            name,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            (prof['speciality'] as String?) ?? 'Enseignant',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: AppColors.slate500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Ce professeur sera désactivé.',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
            ],
          ),
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actions: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SizedBox(
                  height: 40,
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF6B7280),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Annuler', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  height: 40,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      ref.read(professorsProvider.notifier).toggleArchive([id], false);
                      ref.read(undoRedoProvider.notifier).recordAction(
                        AppAction(
                          scope: 'professors',
                          title: 'Désactivation professeur',
                          description: 'Désactivation de $name',
                          undo: (r) async {
                            await r.read(professorsProvider.notifier).toggleArchive([id], true);
                          },
                          redo: (r) async {
                            await r.read(professorsProvider.notifier).toggleArchive([id], false);
                          },
                        ),
                      );
                      if (mounted) FeedbackPill.showSuccess(context, 'Professeur "$name" désactivé');
                    },
                    icon: const Icon(Icons.pause_circle_outline_rounded, size: 16),
                    label: const Text('Désactiver', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.warning,
                      foregroundColor: Colors.white,
                      elevation: 2,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _confirmUnarchiveProfessor(BuildContext context, Map<String, dynamic> prof) {
    final name = prof['full_name'] as String? ?? 'N/A';
    final id = prof['id'] as String? ?? '';
    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.08),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Row(
            children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(color: AppColors.successSoft, borderRadius: BorderRadius.circular(8)),
                child: const Icon(Icons.check_circle_outline_rounded, color: AppColors.success, size: 18),
              ),
              const SizedBox(width: 12),
              const Text('Activer ce professeur ?', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ],
          ),
          content: Text('Le professeur "$name" sera réactivé.'),
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actions: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SizedBox(
                  height: 40,
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF6B7280),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Annuler', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  height: 40,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      ref.read(professorsProvider.notifier).toggleArchive([id], true);
                      ref.read(undoRedoProvider.notifier).recordAction(
                        AppAction(
                          scope: 'professors',
                          title: 'Activation professeur',
                          description: 'Activation de $name',
                          undo: (r) async {
                            await r.read(professorsProvider.notifier).toggleArchive([id], false);
                          },
                          redo: (r) async {
                            await r.read(professorsProvider.notifier).toggleArchive([id], true);
                          },
                        ),
                      );
                      if (mounted) FeedbackPill.showSuccess(context, 'Professeur "$name" activé');
                    },
                    icon: const Icon(Icons.check_circle_outline_rounded, size: 16),
                    label: const Text('Activer', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.success,
                      foregroundColor: Colors.white,
                      elevation: 2,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteProfessor(BuildContext context, Map<String, dynamic> prof) {
    final name = prof['full_name'] as String? ?? 'N/A';
    final id = prof['id'] as String? ?? '';
    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.08),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Row(
            children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(color: AppColors.errorSoft, borderRadius: BorderRadius.circular(8)),
                child: const Icon(Icons.warning_amber_rounded, color: AppColors.error, size: 18),
              ),
              const SizedBox(width: 12),
              const Text('Supprimer professeur ?', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Voulez-vous vraiment supprimer "$name" ?'),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.slate50,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, size: 16, color: AppColors.textTertiary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('ID: $id', style: const TextStyle(fontSize: 11, color: AppColors.textTertiary, fontFamily: 'monospace')),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actions: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: TextButton.styleFrom(foregroundColor: const Color(0xFF6B7280), padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12)),
                  child: const Text('Annuler', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: () {
                    final actionSchoolId = ref.read(authTenantProvider).schoolId;
                    if (actionSchoolId == null || actionSchoolId.isEmpty) return;
                    final profSnapshot = Map<String, dynamic>.from(prof);
                    Navigator.pop(ctx);
                    ref.read(professorsProvider.notifier).delete(id);
                    ref.read(undoRedoProvider.notifier).recordAction(
                      AppAction(
                        scope: 'professors',
                        title: 'Suppression professeur',
                        description: 'Suppression de "$name"',
                        undo: (r) async {
                          final schoolId = r.read(authTenantProvider).schoolId;
                          if (schoolId == null ||
                              schoolId.isEmpty ||
                              schoolId != actionSchoolId ||
                              (profSnapshot['school_id'] != null && profSnapshot['school_id'] != schoolId)) {
                            return;
                          }
                          await SupabaseConfig.adminClient.from('users').upsert({
                            'id': profSnapshot['id'],
                            'school_id': schoolId,
                            'role': profSnapshot['role'] ?? 'teacher',
                            'full_name': profSnapshot['full_name'],
                            'email': profSnapshot['email'],
                            'phone': profSnapshot['phone'],
                            'photo_url': profSnapshot['photo_url'],
                            'gender': profSnapshot['gender'],
                            'is_active': profSnapshot['is_active'] ?? true,
                          });
                          await r.read(professorsProvider.notifier).refresh(showLoading: false);
                        },
                        redo: (r) async {
                          if (r.read(authTenantProvider).schoolId != actionSchoolId) return;
                          await r.read(professorsProvider.notifier).delete(id);
                        },
                      ),
                    );
                    if (mounted) FeedbackPill.showSuccess(context, 'Professeur "$name" supprimé');
                  },
                  icon: const Icon(Icons.delete_outline, size: 16),
                  label: const Text('Supprimer', style: TextStyle(fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white, elevation: 0, padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDrawerFilterLabel(String text) {
    return Text(
      text,
      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: AppColors.textTertiary),
    );
  }

  Widget _buildDrawerDropdown<T>({
    required T? value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          borderRadius: BorderRadius.circular(8),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }

  // ── Floating Selection Bar ───────────────────────────────────────────────

  Widget _buildFloatingSelectionBar(BuildContext context) {
    final count = _selectedProfIds.length;
    final profsAsync = ref.read(professorsProvider);
    final allProfs = profsAsync.value ?? [];
    final selectedProfs = allProfs.where((p) => _selectedProfIds.contains(p['id'])).toList();
    final allInactive = selectedProfs.isNotEmpty && selectedProfs.every((p) => p['is_active'] != true);
    final visActions = resolveBulkVisibilityActions(selectedProfs);
    final pluralSuffix = selectedProfs.length > 1 ? 's' : '';

    return Material(
      elevation: 12,
      borderRadius: BorderRadius.circular(10),
      color: const Color(0xFF111827),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Count badge
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                border: Border(right: BorderSide(color: Colors.white.withOpacity(0.15))),
              ),
              child: Row(
                children: [
                  Container(
                    width: 22, height: 22,
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Center(
                      child: Text('$count', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text('Sélectionnés', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white)),
                ],
              ),
            ),
            // Actions
            if (visActions.showVisibleAction)
              _buildSelectionAction(
                Icons.visibility_rounded,
                'Rendre visible$pluralSuffix',
                const Color(0xFF86EFAC),
                () => _bulkSetStudentVisibility(context, true),
              ),
            if (visActions.showHideAction)
              _buildSelectionAction(
                Icons.visibility_off_outlined,
                'Masquer',
                const Color(0xFFFCD34D),
                () => _bulkSetStudentVisibility(context, false),
              ),
            if (allInactive)
              _buildSelectionAction(Icons.check_circle_outline_rounded, 'Activer', Colors.white, () => _bulkUnarchive(context))
            else
              _buildSelectionAction(Icons.pause_circle_outline_rounded, 'Désactiver', Colors.white70, () => _bulkArchive(context)),
            _buildSelectionAction(Icons.delete_outline, 'Supprimer', const Color(0xFFFCA5A5), () => _bulkDelete(context)),
            // Close button
            Container(
              margin: const EdgeInsets.only(left: 4),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: Colors.white.withOpacity(0.15))),
              ),
              child: IconButton(
                icon: const Icon(Icons.close, size: 16, color: Colors.white60),
                onPressed: () => setState(() => _selectedProfIds.clear()),
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectionAction(IconData icon, String label, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: color)),
          ],
        ),
      ),
    );
  }

  void _bulkArchive(BuildContext context) {
    final count = _selectedProfIds.length;
    final profsAsync = ref.read(professorsProvider);
    final allProfs = profsAsync.value ?? [];
    final selectedProfs = allProfs.where((p) => _selectedProfIds.contains(p['id'])).toList();
    final singleProf = selectedProfs.length == 1 ? selectedProfs.first : null;

    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.08),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Row(
            children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(color: AppColors.warningSoft, borderRadius: BorderRadius.circular(8)),
                child: const Icon(Icons.pause_circle_outline_rounded, color: AppColors.warning, size: 18),
              ),
              const SizedBox(width: 12),
              Text(
                count == 1 && singleProf != null
                    ? 'Désactiver ce professeur ?'
                    : 'Désactiver $count professeur${count > 1 ? 's' : ''} ?',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ],
          ),
          content: count == 1 && singleProf != null
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(30),
                        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.5),
                      ),
                      child: Row(
                        children: [
                          UserAvatar(
                            name: singleProf['full_name'] as String? ?? 'Professeur',
                            photoUrl: singleProf['photo_url'] as String?,
                            radius: 18,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  singleProf['full_name'] as String? ?? 'Professeur',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  (singleProf['speciality'] as String?) ?? 'Enseignant',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.slate500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Ce professeur sera désactivé.',
                      style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                    ),
                  ],
                )
              : Text('$count professeur${count > 1 ? 's seront désactivés' : ' sera désactivé'}.'),
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actions: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SizedBox(
                  height: 40,
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF6B7280),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Annuler', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  height: 40,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      final ids = _selectedProfIds.toList();
                      final allProfs = ref.read(professorsProvider).value ?? [];
                      final selectedNames = allProfs
                          .where((p) => ids.contains(p['id']))
                          .map((p) => p['full_name'] as String? ?? '')
                          .where((n) => n.isNotEmpty)
                          .toList();
                      final namesStr = selectedNames.isEmpty
                          ? '$count professeur(s)'
                          : (selectedNames.length == 1
                              ? '"${selectedNames.first}"'
                              : (selectedNames.length <= 3
                                  ? selectedNames.map((n) => '"$n"').join(', ')
                                  : '${selectedNames.take(2).map((n) => '"$n"').join(', ')} et ${selectedNames.length - 2} autres'));
                      setState(() => _selectedProfIds.clear());
                      Navigator.pop(ctx);
                      ref.read(professorsProvider.notifier).toggleArchive(ids, false);
                      ref.read(undoRedoProvider.notifier).recordAction(
                        AppAction(
                          scope: 'professors',
                          title: 'Désactivation en masse',
                          description: 'Désactivation de $namesStr',
                          undo: (r) async {
                            await r.read(professorsProvider.notifier).toggleArchive(ids, true);
                          },
                          redo: (r) async {
                            await r.read(professorsProvider.notifier).toggleArchive(ids, false);
                          },
                        ),
                      );
                      if (mounted) {
                        FeedbackPill.showSuccess(context, 'Professeur${count > 1 ? 's' : ''} $namesStr désactivé${count > 1 ? 's' : ''}');
                      }
                    },
                    icon: const Icon(Icons.pause_circle_outline_rounded, size: 16),
                    label: const Text('Désactiver', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.warning,
                      foregroundColor: Colors.white,
                      elevation: 2,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _bulkUnarchive(BuildContext context) {
    final count = _selectedProfIds.length;
    final profsAsync = ref.read(professorsProvider);
    final allProfs = profsAsync.value ?? [];
    final selectedProfs = allProfs.where((p) => _selectedProfIds.contains(p['id'])).toList();
    final singleProf = selectedProfs.length == 1 ? selectedProfs.first : null;

    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.08),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Row(
            children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(color: AppColors.successSoft, borderRadius: BorderRadius.circular(8)),
                child: const Icon(Icons.check_circle_outline_rounded, color: AppColors.success, size: 18),
              ),
              const SizedBox(width: 12),
              Text(
                count == 1 && singleProf != null
                    ? 'Activer ce professeur ?'
                    : 'Activer $count professeur${count > 1 ? 's' : ''} ?',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ],
          ),
          content: count == 1 && singleProf != null
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(30),
                        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.5),
                      ),
                      child: Row(
                        children: [
                          UserAvatar(
                            name: singleProf['full_name'] as String? ?? 'Professeur',
                            photoUrl: singleProf['photo_url'] as String?,
                            radius: 18,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  singleProf['full_name'] as String? ?? 'Professeur',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  (singleProf['speciality'] as String?) ?? 'Enseignant',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.slate500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Ce professeur sera réactivé.',
                      style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                    ),
                  ],
                )
              : Text('$count professeur${count > 1 ? 's seront activés' : ' sera activé'}.'),
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actions: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SizedBox(
                  height: 40,
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF6B7280),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Annuler', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  height: 40,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      final ids = _selectedProfIds.toList();
                      final allProfs = ref.read(professorsProvider).value ?? [];
                      final selectedNames = allProfs
                          .where((p) => ids.contains(p['id']))
                          .map((p) => p['full_name'] as String? ?? '')
                          .where((n) => n.isNotEmpty)
                          .toList();
                      final namesStr = selectedNames.isEmpty
                          ? '$count professeur(s)'
                          : (selectedNames.length == 1
                              ? '"${selectedNames.first}"'
                              : (selectedNames.length <= 3
                                  ? selectedNames.map((n) => '"$n"').join(', ')
                                  : '${selectedNames.take(2).map((n) => '"$n"').join(', ')} et ${selectedNames.length - 2} autres'));
                      setState(() => _selectedProfIds.clear());
                      Navigator.pop(ctx);
                      ref.read(professorsProvider.notifier).toggleArchive(ids, true);
                      ref.read(undoRedoProvider.notifier).recordAction(
                        AppAction(
                          scope: 'professors',
                          title: 'Activation en masse',
                          description: 'Activation de $namesStr',
                          undo: (r) async {
                            await r.read(professorsProvider.notifier).toggleArchive(ids, false);
                          },
                          redo: (r) async {
                            await r.read(professorsProvider.notifier).toggleArchive(ids, true);
                          },
                        ),
                      );
                      if (mounted) {
                        FeedbackPill.showSuccess(context, 'Professeur${count > 1 ? 's' : ''} $namesStr activé${count > 1 ? 's' : ''}');
                      }
                    },
                    icon: const Icon(Icons.check_circle_outline_rounded, size: 16),
                    label: const Text('Activer', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.success,
                      foregroundColor: Colors.white,
                      elevation: 2,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _bulkDelete(BuildContext context) {
    final count = _selectedProfIds.length;
    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.08),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Row(
            children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(color: AppColors.errorSoft, borderRadius: BorderRadius.circular(8)),
                child: const Icon(Icons.warning_amber_rounded, color: AppColors.error, size: 18),
              ),
              const SizedBox(width: 12),
              Text('Supprimer $count professeur${count > 1 ? 's' : ''} ?', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ],
          ),
          content: Text('Cette action est irréversible. $count professeur${count > 1 ? 's seront supprimés' : ' sera supprimé'} définitivement.'),
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actions: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF6B7280),
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  ),
                  child: const Text('Annuler', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: () {
                    final ids = _selectedProfIds.toList();
                    final profsAsync = ref.read(professorsProvider);
                    final allProfs = profsAsync.value ?? [];
                    final selectedProfs = allProfs.where((p) => ids.contains(p['id'])).toList();
                    final snapshots = selectedProfs.map((p) => Map<String, dynamic>.from(p)).toList();
                    final selectedNames = selectedProfs
                        .map((p) => p['full_name'] as String? ?? '')
                        .where((n) => n.isNotEmpty)
                        .toList();
                    final namesStr = selectedNames.isEmpty
                        ? '$count professeur(s)'
                        : (selectedNames.length == 1
                            ? '"${selectedNames.first}"'
                            : (selectedNames.length <= 3
                                ? selectedNames.map((n) => '"$n"').join(', ')
                                : '${selectedNames.take(2).map((n) => '"$n"').join(', ')} et ${selectedNames.length - 2} autres'));
                    final actionSchoolId = ref.read(authTenantProvider).schoolId;
                    if (actionSchoolId == null || actionSchoolId.isEmpty) return;
                    setState(() => _selectedProfIds.clear());
                    Navigator.pop(ctx);
                    ref.read(professorsProvider.notifier).bulkDelete(ids);
                    ref.read(undoRedoProvider.notifier).recordAction(
                      AppAction(
                        scope: 'professors',
                        title: 'Suppression en masse',
                        description: 'Suppression de $namesStr',
                        undo: (r) async {
                          final schoolId = r.read(authTenantProvider).schoolId;
                          if (schoolId == null ||
                              schoolId.isEmpty ||
                              schoolId != actionSchoolId) {
                            return;
                          }
                          for (final p in snapshots) {
                            if (p['school_id'] != null && p['school_id'] != schoolId) {
                              continue;
                            }
                            await SupabaseConfig.adminClient.from('users').upsert({
                              'id': p['id'],
                              'school_id': schoolId,
                              'role': p['role'] ?? 'teacher',
                              'full_name': p['full_name'],
                              'email': p['email'],
                              'phone': p['phone'],
                              'photo_url': p['photo_url'],
                              'gender': p['gender'],
                              'is_active': p['is_active'] ?? true,
                            });
                          }
                          await r.read(professorsProvider.notifier).refresh(showLoading: false);
                        },
                        redo: (r) async {
                          if (r.read(authTenantProvider).schoolId != actionSchoolId) return;
                          await r.read(professorsProvider.notifier).bulkDelete(ids);
                        },
                      ),
                    );
                    if (mounted) {
                      FeedbackPill.showSuccess(context, 'Professeur${count > 1 ? 's' : ''} $namesStr supprimé${count > 1 ? 's' : ''}');
                    }
                  },
                  icon: const Icon(Icons.delete_outline, size: 16),
                  label: Text('Supprimer $count', style: const TextStyle(fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.error, foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }


  Widget _headerLabel(String text, {Alignment alignment = Alignment.centerLeft, TextAlign textAlign = TextAlign.left}) {
    return Container(
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text(
        text,
        textAlign: textAlign,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: AppColors.textTertiary,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  // ── Table ─────────────────────────────────────────────────────────────────

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: const BoxDecoration(
                color: Color(0xFFF1F5F9),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.school_outlined,
                size: 32,
                color: Color(0xFF94A3B8),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Aucun enseignant trouvé',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: Color(0xFF1E293B),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _searchQuery.isNotEmpty
                  ? 'Essayez de modifier votre recherche ou vos filtres.'
                  : 'Aucun enseignant enregistré pour cet établissement.',
              style: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfessorTagWrap({
    required List<String> displayTags,
    required List<String> tooltipTags,
    required Color Function(String fullTag, int index) colorBuilder,
    Color Function(Color accent)? bgColorBuilder,
  }) {
    if (displayTags.isEmpty) {
      return const Center(
        child: Text(
          '—',
          style: TextStyle(fontSize: 12, color: AppColors.textTertiary),
        ),
      );
    }
    return Tooltip(
      message: tooltipTags.join(' • '),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            alignment: WrapAlignment.center,
            children: List.generate(displayTags.length, (i) {
              final label = displayTags[i];
              final full = i < tooltipTags.length ? tooltipTags[i] : label;
              final accent = colorBuilder(full, i);
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: bgColorBuilder?.call(accent) ?? accent.withOpacity(0.10),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: accent,
                  ),
                  softWrap: false,
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  Widget _buildTable(BuildContext context, List<Map<String, dynamic>> professors) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        const checkboxW = 40.0;
        const actionsW = 40.0;
        const phoneW = 115.0;
        const specialityW = 160.0;
        const niveauxW = 120.0;
        const classesW = 140.0;
        const appVisW = 96.0;
        const dateJoinedW = 86.0;
        final nameW = (availableWidth - checkboxW - phoneW - specialityW - niveauxW - classesW - appVisW - dateJoinedW - actionsW).clamp(185.0, 320.0);

        if (professors.isEmpty) {
          return Column(
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: availableWidth),
                  child: Container(
                    height: 44,
                    color: const Color(0xFFF9FAFB),
                    child: Row(
                      children: [
                        SizedBox(
                          width: checkboxW,
                          child: Center(
                            child: SizedBox(
                              width: 16,
                              height: 16,
                              child: Checkbox(
                                value: false,
                                onChanged: null,
                                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                                side: BorderSide(color: AppColors.slate300, width: 1.5),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(width: nameW, child: _headerLabel('NOM COMPLET / EMAIL')),
                        SizedBox(width: specialityW, child: _headerLabel('SPÉCIALITÉ', alignment: Alignment.center, textAlign: TextAlign.center)),
                        SizedBox(width: niveauxW, child: _headerLabel('NIVEAUX', alignment: Alignment.center, textAlign: TextAlign.center)),
                        SizedBox(width: classesW, child: _headerLabel('CLASSES', alignment: Alignment.center, textAlign: TextAlign.center)),
                        SizedBox(width: appVisW, child: _headerLabel('APP ÉLÈVE', alignment: Alignment.center, textAlign: TextAlign.center)),
                        SizedBox(width: phoneW, child: _headerLabel('TÉLÉPHONE', alignment: Alignment.center, textAlign: TextAlign.center)),
                        SizedBox(width: dateJoinedW, child: _headerLabel('CRÉÉ LE', alignment: Alignment.center, textAlign: TextAlign.center)),
                        SizedBox(width: actionsW),
                      ],
                    ),
                  ),
                ),
              ),
              const Divider(height: 1, thickness: 1, color: Color(0xFFE2E8F0)),
              Expanded(
                child: _buildEmptyState(),
              ),
            ],
          );
        }

        final allPageSelected = professors.isNotEmpty && professors.every((p) => _selectedProfIds.contains(p['id']));

        return SingleChildScrollView(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: availableWidth),
              child: DataTable(
                    columnSpacing: 12,
                    horizontalMargin: 0,
                    dataRowMinHeight: 60,
                    dataRowMaxHeight: double.infinity,
                    headingRowHeight: 44,
                  headingRowColor: WidgetStateProperty.all(const Color(0xFFF9FAFB)),
                  headingTextStyle: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppColors.textTertiary,
                    fontSize: 11,
                    letterSpacing: 0.5,
                  ),
                  showCheckboxColumn: false,
                  columns: [
                    DataColumn(
                      label: SizedBox(
                        width: checkboxW,
                        child: Center(
                          child: SizedBox(
                            width: 16, height: 16,
                            child: Checkbox(
                              value: allPageSelected && professors.isNotEmpty,
                              tristate: false,
                              onChanged: (v) {
                                setState(() {
                                  if (allPageSelected) {
                                    for (final p in professors) _selectedProfIds.remove(p['id']);
                                  } else {
                                    for (final p in professors) _selectedProfIds.add(p['id'] as String);
                                  }
                                });
                              },
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                              side: BorderSide(color: AppColors.slate300, width: 1.5),
                              activeColor: AppColors.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    DataColumn(label: SizedBox(width: nameW, child: _headerLabel('NOM COMPLET / EMAIL'))),
                    DataColumn(label: SizedBox(width: specialityW, child: _headerLabel('SPÉCIALITÉ', alignment: Alignment.center, textAlign: TextAlign.center))),
                    DataColumn(label: SizedBox(width: niveauxW, child: _headerLabel('NIVEAUX', alignment: Alignment.center, textAlign: TextAlign.center))),
                    DataColumn(label: SizedBox(width: classesW, child: _headerLabel('CLASSES', alignment: Alignment.center, textAlign: TextAlign.center))),
                    DataColumn(label: SizedBox(width: appVisW, child: _headerLabel('APP ÉLÈVE', alignment: Alignment.center, textAlign: TextAlign.center))),
                    DataColumn(label: SizedBox(width: phoneW, child: _headerLabel('TÉLÉPHONE', alignment: Alignment.center, textAlign: TextAlign.center))),
                    DataColumn(label: SizedBox(width: dateJoinedW, child: _headerLabel('CRÉÉ LE', alignment: Alignment.center, textAlign: TextAlign.center))),
                    DataColumn(label: SizedBox(width: actionsW, child: Container())),
                  ],
                  rows: professors.map((prof) {
                    final id = prof['id'] as String? ?? '';
                    final name = prof['full_name'] as String? ?? 'N/A';
                    final email = prof['email'] as String? ?? '';
                    final phone = prof['phone'] as String? ?? '';
                    final isActiveProf = prof['is_active'] == true;
                    final isVisibleInApp = prof['visible_in_student_app'] != false;
                    final gender = prof['gender'] as String? ?? '';
                    final photoUrl = prof['photo_url'] as String?;
                    final speciality = prof['speciality'] as String?;
                    final profClasses = (prof['classes'] as List?)?.cast<String>() ?? [];
                    final profClassShortcuts =
                        (prof['class_shortcuts'] as List?)?.cast<String>() ??
                        profClasses
                            .map((c) => shortenProfessorClassLabel(c))
                            .toList();
                    final profNiveaux = (prof['niveaux'] as List?)?.cast<String>() ?? [];
                    final createdAt = prof['created_at'] != null ? DateTime.tryParse(prof['created_at']) : null;
                    final isSelected = _selectedProfIds.contains(id);

                    return DataRow(
                      color: WidgetStateProperty.resolveWith<Color?>((states) {
                        if (isSelected) return const Color(0xFFF5F3FF).withOpacity(0.4);
                        if (states.contains(WidgetState.hovered)) return const Color(0xFFF9FAFB);
                        return null;
                      }),
                      cells: [
                        DataCell(
                          SizedBox(
                            width: checkboxW,
                            child: Center(
                              child: SizedBox(
                                width: 16, height: 16,
                                child: Checkbox(
                                  value: isSelected,
                                  onChanged: (v) {
                                    setState(() {
                                      if (v == true) {
                                        _selectedProfIds.add(id);
                                      } else {
                                        _selectedProfIds.remove(id);
                                      }
                                    });
                                  },
                                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                                  side: BorderSide(color: AppColors.slate300, width: 1.5),
                                  activeColor: AppColors.primary,
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Name + Email + Avatar
                        DataCell(
                          SizedBox(
                            width: nameW,
                            child: Row(
                              children: [
                                UserAvatar(
                                  name: name,
                                  photoUrl: photoUrl,
                                  gender: gender,
                                  radius: 17,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              name,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 13,
                                                color: isActiveProf ? AppColors.textPrimary : AppColors.textTertiary,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (!isActiveProf) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFFEF2F2),
                                                borderRadius: BorderRadius.circular(100),
                                              ),
                                              child: const Text(
                                                'Inactif',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w600,
                                                  color: Color(0xFFDC2626),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        email,
                                        style: TextStyle(fontSize: 11, color: AppColors.textTertiary),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          onTap: id.isNotEmpty ? () => context.push('/teachers/$id') : null,
                        ),
                        // Speciality (all assigned subjects, with shortcuts when long)
                        DataCell(
                          SizedBox(
                            width: specialityW,
                            child: Builder(
                              builder: (context) {
                                final allSubjects =
                                    (prof['all_subjects'] as List?)?.cast<String>() ??
                                        (speciality != null ? [speciality] : <String>[]);
                                final subjectCodes =
                                    (prof['subject_codes'] as Map?)?.cast<String, String>() ??
                                        const <String, String>{};
                                final shortSubjects = allSubjects
                                    .map(
                                      (s) => shortenProfessorSubjectLabel(
                                        s,
                                        code: subjectCodes[s],
                                      ),
                                    )
                                    .toList();
                                return _buildProfessorTagWrap(
                                  displayTags: shortSubjects,
                                  tooltipTags: allSubjects,
                                  colorBuilder: (full, _) => _specialityColor(full),
                                );
                              },
                            ),
                          ),
                        ),
                        // Niveaux (all assigned levels, shortened if long)
                        DataCell(
                          SizedBox(
                            width: niveauxW,
                            child: Builder(
                              builder: (context) {
                                final niveauNames =
                                    (prof['niveau_names'] as Map?)?.cast<String, String>() ??
                                        const <String, String>{};
                                final shortNiveaux = profNiveaux
                                    .map(
                                      (n) => shortenProfessorNiveauLabel(
                                        niveauNames[n] ?? n,
                                        code: n,
                                      ),
                                    )
                                    .toList();
                                final fullNiveaux = profNiveaux
                                    .map((n) => niveauNames[n] ?? n)
                                    .toList();
                                return _buildProfessorTagWrap(
                                  displayTags: shortNiveaux,
                                  tooltipTags: fullNiveaux,
                                  colorBuilder: (full, _) => _specialityColor(full),
                                );
                              },
                            ),
                          ),
                        ),
                        // Classes (all assigned classes, using saved/derived class shortcuts)
                        DataCell(
                          SizedBox(
                            width: classesW,
                            child: _buildProfessorTagWrap(
                              displayTags: profClassShortcuts,
                              tooltipTags: profClasses,
                              colorBuilder: (_, __) => AppColors.textSecondary,
                              bgColorBuilder: (_) => AppColors.successSoft,
                            ),
                          ),
                        ),
                      // App Élève visibility toggle switch
                      DataCell(
                        SizedBox(
                          width: appVisW,
                          child: Center(
                            child: Tooltip(
                              message: isVisibleInApp
                                  ? 'Visible sur l\'app élève (cliquer pour masquer)'
                                  : 'Masqué sur l\'app élève (cliquer pour afficher)',
                              child: ModernAnimatedSwitch(
                                value: isVisibleInApp,
                                onChanged: (val) =>
                                    _toggleStudentVisibility(prof, val),
                              ),
                            ),
                          ),
                        ),
                      ),
                      // Phone (centered)
                      DataCell(
                        SizedBox(
                          width: phoneW,
                          child: Center(
                            child: Text(phone.isNotEmpty ? phone : '—', style: const TextStyle(fontSize: 12, color: Color(0xFF4B5563))),
                          ),
                        ),
                      ),
                      // Date joined
                      DataCell(
                        SizedBox(
                          width: dateJoinedW,
                          child: Text(
                            createdAt != null ? DateFormat('d MMM yyyy', 'fr_FR').format(createdAt) : '—',
                            style: TextStyle(fontSize: 12, color: AppColors.textTertiary),
                          ),
                        ),
                      ),
                      // Three-dots actions menu
                      DataCell(
                        SizedBox(
                          width: actionsW,
                          child: PopupMenuButton<String>(
                            icon: Icon(Icons.more_horiz, size: 18, color: AppColors.textTertiary),
                            tooltip: 'Actions',
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            elevation: 8,
                            offset: const Offset(-160, 40),
                            onSelected: (action) => _handleProfessorAction(action, prof),
                            itemBuilder: (ctx) => [
                              _buildProfPopupItem('view', Icons.visibility_outlined, 'Voir profil', AppColors.success),
                              if (isVisibleInApp)
                                _buildProfPopupItem('hide_in_app', Icons.visibility_off_outlined, 'Masquer sur l\'app', const Color(0xFFD97706))
                              else
                                _buildProfPopupItem('show_in_app', Icons.visibility_rounded, 'Afficher sur l\'app', const Color(0xFF059669)),
                              if (isActiveProf)
                                _buildProfPopupItem('archive', Icons.pause_circle_outline_rounded, 'Désactiver', AppColors.warning)
                              else
                                _buildProfPopupItem('unarchive', Icons.check_circle_outline_rounded, 'Activer', AppColors.success),
                              const PopupMenuDivider(),
                              _buildProfPopupItem('delete', Icons.delete_outline_rounded, 'Supprimer', AppColors.error),
                            ],
                          ),
                        ),
                      ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
          );
      },
    );
  }

  // ── Pagination ────────────────────────────────────────────────────────────

  Widget _buildPagination(int totalItems) {
    if (totalItems == 0) return const SizedBox.shrink();
    final slice = paginateCount(totalItems, page: _currentPage, perPage: _itemsPerPage);
    return AdminPaginationBar(
      slice: slice,
      itemsPerPage: _itemsPerPage,
      perPageOptions: const [10, 20, 50, 100],
      borderRadius: BorderRadius.zero,
      onItemsPerPageChanged: (v) => setState(() {
        _itemsPerPage = v;
        _currentPage = 1;
      }),
      onPageChanged: (p) => setState(() => _currentPage = p),
    );
  }

  // ── Add Professor Dialog ──────────────────────────────────────────────────

  void _showAddProfessorDialog(BuildContext context) {
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final Set<String> selectedSubjectIds = {};
    final formKey = GlobalKey<FormState>();
    bool visibleInStudentApp = true;
    bool isCreating = false;

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 110),
      transitionBuilder: (ctx, a1, a2, child) {
        final curve = CurvedAnimation(parent: a1, curve: Curves.easeOutCubic);
        return BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 6 * a1.value, sigmaY: 6 * a1.value),
          child: FadeTransition(
              opacity: curve,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.92, end: 1.0).animate(curve),
                child: child,
              ),
          ),
        );
      },
      pageBuilder: (ctx, _, __) {
        return Center(
          child: Material(
            color: Colors.transparent,
            child: StatefulBuilder(builder: (ctx, setDialogState) {
              return Container(
                width: 480,
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.9,
                ),
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.12), blurRadius: 24)],
                ),
                child: SingleChildScrollView(
                  child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Dialog header
                      Row(
                        children: [
                          Container(
                            width: 36, height: 36,
                            decoration: BoxDecoration(
                              color: const Color(0xFFEEF2FF),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.person_add_rounded, color: Color(0xFF6366F1), size: 18),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Nouveau professeur', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                                Text('Créer un nouveau professeur', style: TextStyle(fontSize: 11, color: Color(0xFF9CA3AF))),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            icon: const Icon(Icons.close_rounded, size: 20),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      const Divider(height: 1, color: Color(0xFFF1F1F5)),
                      const SizedBox(height: 20),

                      // ── INFORMATIONS PERSONNELLES ──
                      Row(
                        children: [
                          Container(width: 3, height: 15, decoration: BoxDecoration(color: const Color(0xFF6366F1), borderRadius: BorderRadius.circular(2))),
                          const SizedBox(width: 8),
                          const Text('INFORMATIONS PERSONNELLES', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF4B5563), letterSpacing: 0.8)),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Full name
                      _dialogFieldLabel('NOM COMPLET'),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: nameCtrl,
                        style: const TextStyle(fontSize: 13),
                        validator: (v) => (v == null || v.trim().isEmpty) ? 'Champ requis' : null,
                        decoration: _dialogInputDeco(hint: 'Ex: Ahmed Ben Salah', icon: Icons.person_outline_rounded),
                      ),
                      const SizedBox(height: 14),

                      // Email
                      _dialogFieldLabel('EMAIL'),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: emailCtrl,
                        style: const TextStyle(fontSize: 13),
                        keyboardType: TextInputType.emailAddress,
                        inputFormatters: [
                          FilteringTextInputFormatter.deny(RegExp(r'\s')),
                        ],
                        validator: (v) {
                          final trimmed = v?.trim() ?? '';
                          if (trimmed.isEmpty) return 'Champ requis';
                          final emailRegex = RegExp(r'^[\w\.-]+@([\w-]+\.)+[\w-]{2,4}$');
                          if (!emailRegex.hasMatch(trimmed)) return 'Format email invalide';
                          return null;
                        },
                        decoration: _dialogInputDeco(hint: 'prof@ecole.tn', icon: Icons.email_outlined),
                      ),
                      const SizedBox(height: 14),

                      // Phone — Chiffres uniquement
                      _dialogFieldLabel('TÉLÉPHONE'),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: phoneCtrl,
                        style: const TextStyle(fontSize: 13),
                        keyboardType: TextInputType.phone,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(12),
                        ],
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) return null; // optional
                          final trimmed = v.trim();
                          if (trimmed.length < 8) return 'Numéro trop court (min 8 chiffres)';
                          return null;
                        },
                        decoration: _dialogInputDeco(hint: 'XX XXX XXX', icon: Icons.phone_outlined),
                      ),
                      const SizedBox(height: 14),
                      const SizedBox(height: 12),

                      // ── MATIÈRES ──
                      Row(
                        children: [
                          Container(width: 3, height: 15, decoration: BoxDecoration(color: const Color(0xFF6366F1), borderRadius: BorderRadius.circular(2))),
                          const SizedBox(width: 8),
                          const Text('MATIÈRES / SPÉCIALITÉS', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF4B5563), letterSpacing: 0.8)),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Subjects (multi-select)
                      _dialogFieldLabel(
                        'MATIÈRES À ENSEIGNER (${selectedSubjectIds.length} sélectionnée(s))',
                      ),
                      const SizedBox(height: 6),
                      Consumer(builder: (context, dialogRef, _) {
                        final subjectsAsync = dialogRef.watch(_subjectsProvider);
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF9FAFB),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFE2E4EA)),
                          ),
                          child: subjectsAsync.when(
                            loading: () => const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Text('Chargement des matières...', style: TextStyle(fontSize: 12, color: Color(0xFF9CA3AF))),
                            ),
                            error: (_, __) => const Text('Impossible de charger les matières', style: TextStyle(fontSize: 12, color: Color(0xFFEF4444))),
                            data: (subjects) {
                              if (subjects.isEmpty) {
                                return const Text(
                                  'Aucune matière active dans cet établissement',
                                  style: TextStyle(fontSize: 12, color: Color(0xFF9CA3AF)),
                                );
                              }
                              return Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: subjects.map((s) {
                                  final sId = s['id']?.toString() ?? '';
                                  final sName = s['name']?.toString() ?? '';
                                  final isSelected = selectedSubjectIds.contains(sId);
                                  return FilterChip(
                                    label: Text(
                                      sName,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                                        color: isSelected ? const Color(0xFF6366F1) : const Color(0xFF374151),
                                      ),
                                    ),
                                    selected: isSelected,
                                    onSelected: (v) => setDialogState(() {
                                      if (v) {
                                        selectedSubjectIds.add(sId);
                                      } else {
                                        selectedSubjectIds.remove(sId);
                                      }
                                    }),
                                    backgroundColor: Colors.white,
                                    selectedColor: const Color(0xFFEEF2FF),
                                    checkmarkColor: const Color(0xFF6366F1),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      side: BorderSide(
                                        color: isSelected ? const Color(0xFF6366F1) : const Color(0xFFE2E4EA),
                                      ),
                                    ),
                                  );
                                }).toList(),
                              );
                            },
                          ),
                        );
                      }),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: visibleInStudentApp ? const Color(0xFFF9FAFB) : const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: visibleInStudentApp ? const Color(0xFFE2E4EA) : const Color(0xFFFCD34D),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              visibleInStudentApp ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                              size: 18,
                              color: visibleInStudentApp ? const Color(0xFF059669) : const Color(0xFFD97706),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Visible sur l\'application élève',
                                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF111827)),
                                  ),
                                  Text(
                                    visibleInStudentApp
                                        ? 'Visible aux élèves (toujours visible dans l\'admin).'
                                        : 'Masqué aux élèves (toujours visible dans l\'admin).',
                                    style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              value: visibleInStudentApp,
                              activeColor: const Color(0xFF6D4CF6),
                              onChanged: (v) => setDialogState(() => visibleInStudentApp = v),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),

                      // Buttons
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          SizedBox(
                            height: 40,
                            child: TextButton(
                              onPressed: () => Navigator.of(ctx).pop(),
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
                            child: ElevatedButton(
                            onPressed: isCreating ? null : () async {
                            if (!formKey.currentState!.validate()) return;
                            setDialogState(() => isCreating = true);
                            try {
                              final schoolId = await SchoolContext.resolveForWidget(
                                Supabase.instance.client,
                                ref,
                              );

                              final autoEmail = emailCtrl.text.trim();
                              final autoPass = 'Teacher@${DateTime.now().millisecondsSinceEpoch}';
                              final phoneVal = phoneCtrl.text.trim();
                              final phoneToStore = phoneVal.isEmpty ? null : phoneVal;

                              // Create teacher securely through Edge Function
                              final createResult = await UserManagementService.createUser(
                                email: autoEmail,
                                password: autoPass,
                                fullName: nameCtrl.text.trim(),
                                role: 'teacher',
                                phone: phoneToStore,
                                schoolId: schoolId,
                                visibleInStudentApp: visibleInStudentApp,
                              );
                              final newTeacherId = (createResult['user'] as Map)['id'] as String;

                              if (selectedSubjectIds.isNotEmpty && schoolId != null) {
                                await SupabaseConfig.adminClient
                                    .from('teacher_assignments')
                                    .insert([
                                      for (final sId in selectedSubjectIds)
                                        {
                                          'school_id': schoolId,
                                          'teacher_id': newTeacherId,
                                          'subject_id': sId,
                                          'is_active': true,
                                        },
                                    ]);
                              }

                              final createdName = nameCtrl.text.trim();
                              if (ctx.mounted) Navigator.of(ctx).pop();
                              ref.invalidate(professorsProvider);
                              if (mounted) {
                                FeedbackPill.showSuccess(
                                  context,
                                  'Professeur "$createdName" créé avec succès',
                                );
                              }
                            } catch (e) {
                              debugPrint('Create professor error: $e');
                              if (mounted) {
                                FeedbackPill.showError(
                                  context,
                                  UserFriendlyError.format(e),
                                );
                              }
                            }
                            if (ctx.mounted) setDialogState(() => isCreating = false);
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF6D4CF6),
                            foregroundColor: Colors.white,
                            disabledBackgroundColor: const Color(0xFF6D4CF6).withOpacity(0.3),
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            elevation: 2,
                          ),
                          child: isCreating
                              ? const IosLoader.small(color: Colors.white)
                              : const Row(mainAxisSize: MainAxisSize.min, children: [
                                  Icon(Icons.check_rounded, size: 18),
                                  SizedBox(width: 8),
                                  Text('Créer le professeur', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                                ]),
                              ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  ),
                ),
              );
            }),
          ),
        );
      },
    );
  }

  static Widget _dialogFieldLabel(String text) => Text(
    text,
    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF9CA3AF), letterSpacing: 1),
  );

  static InputDecoration _dialogInputDeco({required String hint, required IconData icon}) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF9CA3AF)),
    prefixIcon: Icon(icon, size: 16, color: const Color(0xFF9CA3AF)),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E4EA))),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF6366F1), width: 1.5)),
    errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: AppColors.error.withOpacity(0.6))),
    focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.error)),
    isDense: true,
  );
}

// ── Phone Formatter ─────────────────────────────────────────────────────────

class _PhoneFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (!newValue.text.startsWith('+216')) {
      return oldValue;
    }
    return newValue;
  }
}
