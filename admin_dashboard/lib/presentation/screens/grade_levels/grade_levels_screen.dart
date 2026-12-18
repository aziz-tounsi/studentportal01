import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_theme.dart' show AppColors;
import '../../../core/config/supabase_config.dart';
import '../../../core/utils/class_name_helper.dart';
import '../../../core/utils/error_messages.dart';
import '../../../core/utils/school_niveaux_scope.dart';
import '../../providers/auth_provider.dart';
import '../../providers/classes_provider.dart';
import '../../providers/curriculum_provider.dart';
import '../../providers/grade_levels_provider.dart';
import '../../providers/undo_redo_provider.dart';
import '../../widgets/admin_sidebar.dart';
import '../../widgets/skeleton_loader.dart';
import '../../widgets/undo_redo_toolbar_buttons.dart';
import '../../widgets/feedback_pill.dart';

import '../../../data/models/academic_models.dart';

// =====================================================================
// GRADE LEVELS SCREEN — Premium Redesign matching HTML mockup
// =====================================================================

class GradeLevelsScreen extends ConsumerStatefulWidget {
  const GradeLevelsScreen({super.key});
  @override
  ConsumerState<GradeLevelsScreen> createState() => _GradeLevelsScreenState();
}

class _GradeLevelsScreenState extends ConsumerState<GradeLevelsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _searchController = TextEditingController();
  final Set<String> _collapsedCycles = {};
  bool _showFilterPanel = false;
  String? _filterLevelType;
  String? _filterGradeId;
  String? _filterSectionId;
  String? _filterExamTypeId;
  final Set<String> _selectedSectionIds = {};
  final Set<String> _selectedExamTypeIds = {};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _handleUndo() async {
    final notifier = ref.read(undoRedoProvider.notifier);
    if (!ref.read(undoRedoProvider).canUndo('grade_levels')) return;
    try {
      final desc = await notifier.undo('grade_levels');
      if (mounted && desc != null) {
        FeedbackPill.showUndo(context, message: 'Action annulée : $desc');
      }
    } catch (e) {
      if (mounted) FeedbackPill.showError(context, 'Impossible d\'annuler : $e');
    }
  }

  Future<void> _handleRedo() async {
    final notifier = ref.read(undoRedoProvider.notifier);
    if (!ref.read(undoRedoProvider).canRedo('grade_levels')) return;
    try {
      final desc = await notifier.redo('grade_levels');
      if (mounted && desc != null) {
        FeedbackPill.show(context, message: 'Action rétablie : $desc', type: FeedbackPillType.info);
      }
    } catch (e) {
      if (mounted) FeedbackPill.showError(context, 'Impossible de rétablir : $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final stateAsync = ref.watch(gradeLevelsProvider);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () => _handleUndo(),
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): () => _handleUndo(),
        const SingleActivator(LogicalKeyboardKey.keyY, control: true): () => _handleRedo(),
        const SingleActivator(LogicalKeyboardKey.keyY, meta: true): () => _handleRedo(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: const Color(0xFFF6F6F8),
      body: Stack(
        children: [
          Row(
            children: [
              const AdminSidebar(currentRoute: '/grade-levels'),
              Expanded(
                child: Column(
                  children: [
                    _buildHeader(context, stateAsync.asData?.value),
                    _buildTabBar(),
                    Expanded(
                      child: stateAsync.when(
                        loading: () => const GradeLevelsSkeletonLoader(),
                        error: (e, _) => _buildErrorState(e),
                        data: (state) => _buildContent(context, state),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          // Floating selection bar for Filières
          if (_tabController.index == 1 && _selectedSectionIds.isNotEmpty)
            Positioned(
              bottom: 24,
              left: 0,
              right: 0,
              child: Center(
                child: _buildFloatingSelectionBar(
                  count: _selectedSectionIds.length,
                  onDelete: _confirmBulkDeleteSections,
                  onClear: () => setState(() => _selectedSectionIds.clear()),
                ),
              ),
            ),
          // Floating selection bar for Types d'examen
          if (_tabController.index == 2 && _selectedExamTypeIds.isNotEmpty)
            Positioned(
              bottom: 24,
              left: 0,
              right: 0,
              child: Center(
                child: _buildFloatingSelectionBar(
                  count: _selectedExamTypeIds.length,
                  onDelete: _confirmBulkDeleteExamTypes,
                  onClear: () => setState(() => _selectedExamTypeIds.clear()),
                ),
              ),
            ),
          // Filter panel overlay — full-app blur
          if (_showFilterPanel) ...[
            Positioned.fill(
              child: GestureDetector(
                onTap: () => setState(() => _showFilterPanel = false),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                  child: Container(color: Colors.black.withOpacity(0.28)),
                ),
              ),
            ),
            AnimatedPositioned(
              duration: const Duration(milliseconds: 100),
              curve: Curves.easeOut,
              right: 0,
              top: 0,
              bottom: 0,
              width: 380,
              child: _buildFilterPanel(stateAsync.value),
            ),
          ],
        ],
      ),
    ),
  ),
);
  }

  // ====================== HEADER ======================
  Widget _buildHeader(BuildContext context, GradeLevelsState? state) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE9EAF2))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Title
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Niveaux & Filières',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111827),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Gérer les niveaux scolaires, les filières académiques et les types d\'examens associés.',
                  style: TextStyle(fontSize: 13, color: Colors.grey.shade500),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          // Search bar
          SizedBox(
            width: 240,
            height: 40,
            child: TextField(
              controller: _searchController,
              onChanged: (v) => ref.read(gradeLevelsProvider.notifier).setSearch(v),
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Rechercher...',
                hintStyle: TextStyle(color: AppColors.slate400, fontSize: 13),
                prefixIcon: Icon(Icons.search, size: 18, color: AppColors.slate400),
                suffixIcon: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.slate50,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: AppColors.slate200),
                    ),
                    child: Text('⌘K', style: TextStyle(fontSize: 10, color: AppColors.slate400, fontFamily: 'monospace')),
                  ),
                ),
                filled: true,
                fillColor: AppColors.slate50,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.slate200),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.slate200),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: const Color(0xFF655DD5).withOpacity(0.4), width: 1.5),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          // Filter button
          _buildFilterButton(),
          const SizedBox(width: 8),
          const UndoRedoToolbarButtons(scope: 'grade_levels'),
          const SizedBox(width: 16),
          // Ajouter popup button
          _buildAddButton(),
        ],
      ),
    );
  }

  Widget _headerIconButton(IconData icon) {
    return Container(
      width: 36, height: 36,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.slate200),
      ),
      child: IconButton(
        onPressed: () {},
        icon: Icon(icon, size: 20, color: AppColors.slate600),
        padding: EdgeInsets.zero,
      ),
    );
  }

  Widget _buildFilterButton() {
    final hasFilters = _filterLevelType != null ||
        _filterGradeId != null ||
        _filterSectionId != null ||
        _filterExamTypeId != null;
    // Same height & matching the others
    return SizedBox(
      height: 40,
      width: 40,
      child: IconButton(
        icon: const Icon(Icons.filter_list_rounded, size: 20),
        tooltip: 'Filtres',
        onPressed: () => setState(() => _showFilterPanel = !_showFilterPanel),
        color: (_showFilterPanel || hasFilters) ? const Color(0xFF655DD5) : AppColors.slate500,
        style: IconButton.styleFrom(
          backgroundColor: (_showFilterPanel || hasFilters) ? const Color(0xFF655DD5).withOpacity(0.1) : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: (_showFilterPanel || hasFilters) ? const Color(0xFF655DD5).withOpacity(0.2) : Colors.transparent),
          ),
        ),
      ),
    );
  }

  Widget _buildAddButton() {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: PopupMenuButton<String>(
        onSelected: (v) => _showAddDialog(v),
        offset: const Offset(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        itemBuilder: (ctx) => [
          _popupItem('grade', Icons.layers_outlined, 'Ajouter Niveau'),
          _popupItem('section', Icons.account_tree_outlined, 'Ajouter Filière'),
          const PopupMenuDivider(),
          _popupItem('exam', Icons.description_outlined, 'Ajouter Type d\'examen'),
        ],
        child: IgnorePointer(
          child: SizedBox(
            height: 40,
            child: ElevatedButton.icon(
              onPressed: () {},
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
        ),
      ),
    );
  }

  PopupMenuItem<String> _popupItem(String value, IconData icon, String label) {
    return PopupMenuItem(
      value: value,
      child: Row(
        children: [
          Icon(icon, color: const Color(0xFF655DD5), size: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 14, color: Color(0xFF475569)),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(Object error) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, size: 52, color: AppColors.error.withOpacity(0.5)),
          const SizedBox(height: 16),
          Text(
            UserFriendlyError.format(
              error,
              fallback: 'Unable to load grade levels right now. Please try again.',
            ),
            style: TextStyle(color: AppColors.slate500),
          ),
          const SizedBox(height: 16),
          InkWell(
            onTap: () => ref.read(gradeLevelsProvider.notifier).refresh(),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF655DD5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.refresh, size: 18, color: Colors.white),
                  SizedBox(width: 8),
                  Text('Réessayer', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabBar() {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE9EAF2))),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TabBar(
          controller: _tabController,
          isScrollable: true,
          labelColor: const Color(0xFF6D4CF6),
          unselectedLabelColor: const Color(0xFF6B7280),
          indicatorColor: const Color(0xFF6D4CF6),
          indicatorWeight: 2,
          indicatorSize: TabBarIndicatorSize.label,
          tabAlignment: TabAlignment.start,
          dividerColor: Colors.transparent,
          labelPadding: const EdgeInsets.symmetric(horizontal: 12),
          labelStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
          unselectedLabelStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
          tabs: const [
            Tab(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.layers_outlined, size: 16),
                  SizedBox(width: 6),
                  Text('Niveaux'),
                ],
              ),
            ),
            Tab(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.account_tree_outlined, size: 16),
                  SizedBox(width: 6),
                  Text('Filières'),
                ],
              ),
            ),
            Tab(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.description_outlined, size: 16),
                  SizedBox(width: 6),
                  Text('Types d\'examen'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==================== CONTENT AREA ====================
  Widget _buildContent(BuildContext context, GradeLevelsState state) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      child: TabBarView(
        controller: _tabController,
        children: [
          _buildGradesTab(context, state),
          _buildSectionsTab(context, state),
          _buildExamTypesTab(context, state),
        ],
      ),
    );
  }

  List<GradeLevelModel> _applyGradeFilters(List<GradeLevelModel> source) {
    var result = source;
    if (_filterGradeId != null) {
      result = result.where((g) => g.id == _filterGradeId).toList();
    }
    if (_filterSectionId != null) {
      result = result
          .where((g) => g.sections.any((s) => s.id == _filterSectionId))
          .toList();
    }
    return result;
  }

  // ==================== GRADES TAB ====================
  Widget _buildGradesTab(BuildContext context, GradeLevelsState state) {
    final visiblePrimaire =
        (_filterLevelType == null || _filterLevelType == 'primaire')
            ? _applyGradeFilters(state.primaireGrades)
            : const <GradeLevelModel>[];
    final visibleCollege =
        (_filterLevelType == null || _filterLevelType == 'college')
            ? _applyGradeFilters(state.collegeGrades)
            : const <GradeLevelModel>[];
    final visibleSecondaire =
        (_filterLevelType == null || _filterLevelType == 'secondaire')
            ? _applyGradeFilters(state.secondaireGrades)
            : const <GradeLevelModel>[];

    final cycleCards = <Widget>[
      if (visiblePrimaire.isNotEmpty)
        _buildCycleCard(
          title: 'École Primaire',
          icon: Icons.child_care_rounded,
          grades: visiblePrimaire,
          cycleKey: 'primaire',
          state: state,
        ),
      if (visibleCollege.isNotEmpty)
        _buildCycleCard(
          title: 'Collège',
          icon: Icons.domain,
          grades: visibleCollege,
          cycleKey: 'college',
          state: state,
        ),
      if (visibleSecondaire.isNotEmpty)
        _buildCycleCard(
          title: 'Lycée (Secondaire)',
          icon: Icons.account_balance,
          grades: visibleSecondaire,
          cycleKey: 'secondaire',
          state: state,
        ),
    ];

    return SingleChildScrollView(
      child: Column(
        children: [
          for (int i = 0; i < cycleCards.length; i++) ...[
            if (i > 0) const SizedBox(height: 24),
            cycleCards[i],
          ],
          if (cycleCards.isEmpty) _buildEmptyGrades(),
          const SizedBox(height: 16),
          _buildFooter(state),
        ],
      ),
    );
  }

  Widget _buildEmptyGrades() {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 40),
      child: Center(
        child: Column(
          children: [
            Icon(Icons.school_outlined, size: 56, color: AppColors.slate300),
            const SizedBox(height: 16),
            Text('Aucun niveau scolaire', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.slate500)),
            const SizedBox(height: 8),
            Text('Commencez par ajouter un niveau depuis le bouton "Ajouter".', style: TextStyle(fontSize: 13, color: AppColors.slate400)),
          ],
        ),
      ),
    );
  }

  Widget _buildCycleCard({
    required String title,
    required IconData icon,
    required List<GradeLevelModel> grades,
    required String cycleKey,
    required GradeLevelsState state,
  }) {
    final isCollapsed = _collapsedCycles.contains(cycleKey);

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.slate200),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF655DD5).withOpacity(0.05),
            blurRadius: 6,
            offset: const Offset(0, 4),
          ),
          BoxShadow(
            color: const Color(0xFF655DD5).withOpacity(0.03),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // Cycle Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              border: isCollapsed
                  ? null
                  : Border(bottom: BorderSide(color: AppColors.slate200)),
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: const Color(0xFF655DD5).withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Center(
                    child: Icon(icon, color: const Color(0xFF655DD5), size: 20),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.slate200,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${grades.length} NIVEAUX',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: AppColors.slate600,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () => _showGradeDialog(null, cycleKey),
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(Icons.edit, size: 20, color: AppColors.slate400),
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  onTap: () => setState(() {
                    if (isCollapsed) {
                      _collapsedCycles.remove(cycleKey);
                    } else {
                      _collapsedCycles.add(cycleKey);
                    }
                  }),
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      isCollapsed ? Icons.expand_more : Icons.expand_less,
                      size: 20,
                      color: AppColors.slate400,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Cycle Content
          AnimatedCrossFade(
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: grades.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final grade = entry.value;
                  return Column(
                    children: [
                      _buildGradeRow(grade, state),
                      if (idx < grades.length - 1) const SizedBox(height: 16),
                    ],
                  );
                }).toList(),
              ),
            ),
            crossFadeState: isCollapsed
                ? CrossFadeState.showFirst
                : CrossFadeState.showSecond,
            duration: const Duration(milliseconds: 200),
          ),
        ],
      ),
    );
  }

  Widget _buildGradeRow(GradeLevelModel grade, GradeLevelsState state) {
    return _HoverableGradeRow(
      key: ValueKey(grade.id),
      grade: grade,
      state: state,
      onEdit: () => _showGradeDialog(grade),
      onDelete: () => _confirmDeleteGrade(grade),
      onAddClass: () => _showClassDialog(grade, state),
      onClassTap: (cls) => context.push('/classes/${cls.id}'),
      onAssignSection: () => _showAssignSectionDialog(grade, state),
      onRemoveSection: (sId) => _removeSectionFromGrade(grade.id, sId),
    );
  }

  Widget _buildFooter(GradeLevelsState state) {
    final totalStudents = state.gradeLevels.fold<int>(
      0,
      (sum, g) => sum + g.studentCount,
    );
    final totalClasses = state.gradeLevels.fold<int>(
      0,
      (sum, g) => sum + g.classCount,
    );

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.slate200)),
      ),
      child: Row(
        children: [
          Text(
            'Données académiques actuelles',
            style: TextStyle(fontSize: 12, color: AppColors.slate400),
          ),
          const Spacer(),
          Icon(Icons.groups_outlined, size: 16, color: AppColors.slate400),
          const SizedBox(width: 4),
          Text(
            '$totalStudents Élèves au total',
            style: TextStyle(fontSize: 12, color: AppColors.slate400),
          ),
          const SizedBox(width: 24),
          Icon(Icons.meeting_room_outlined, size: 16, color: AppColors.slate400),
          const SizedBox(width: 4),
          Text(
            '$totalClasses Classes actives',
            style: TextStyle(fontSize: 12, color: AppColors.slate400),
          ),
        ],
      ),
    );
  }

  // ==================== SECTIONS TAB ====================
  Widget _buildSectionsTab(BuildContext context, GradeLevelsState state) {
    final sections = state.filteredSections;
    final allSelected = sections.isNotEmpty && sections.every((s) => _selectedSectionIds.contains(s.id));
    final someSelected = _selectedSectionIds.isNotEmpty && !allSelected;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.slate200),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF655DD5).withOpacity(0.05),
            blurRadius: 6,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              border: Border(bottom: BorderSide(color: AppColors.slate200)),
            ),
            child: Row(
              children: [
                Checkbox(
                  value: allSelected,
                  tristate: someSelected,
                  onChanged: sections.isEmpty ? null : (v) {
                    setState(() {
                      if (_selectedSectionIds.length == sections.length) {
                        _selectedSectionIds.clear();
                      } else {
                        _selectedSectionIds.addAll(sections.map((s) => s.id));
                      }
                    });
                  },
                  activeColor: const Color(0xFF655DD5),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: const Color(0xFF655DD5).withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Center(
                    child: Icon(Icons.account_tree, color: Color(0xFF655DD5), size: 20),
                  ),
                ),
                const SizedBox(width: 12),
                const Text(
                  'Filières (Sections)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A)),
                ),
                const SizedBox(width: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.slate200,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${sections.length} FILIÈRES',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: AppColors.slate600, letterSpacing: 0.5),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: sections.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.account_tree_outlined, size: 56, color: AppColors.slate300),
                        const SizedBox(height: 16),
                        Text('Aucune filière', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.slate500)),
                        const SizedBox(height: 8),
                        Text('Ajoutez des filières pour structurer le secondaire.', style: TextStyle(fontSize: 13, color: AppColors.slate400)),
                        const SizedBox(height: 20),
                        InkWell(
                          onTap: () => _showSectionDialog(),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF655DD5),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.add, size: 18, color: Colors.white),
                                SizedBox(width: 8),
                                Text('Ajouter une filière', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: sections.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (ctx, i) => _buildSectionTile(sections[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionTile(SectionModel section) {
    final isSelected = _selectedSectionIds.contains(section.id);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isSelected ? const Color(0xFF655DD5).withOpacity(0.04) : Colors.white,
        border: Border.all(color: isSelected ? const Color(0xFF655DD5).withOpacity(0.4) : AppColors.slate100),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Checkbox(
            value: isSelected,
            onChanged: (v) {
              setState(() {
                if (v == true) {
                  _selectedSectionIds.add(section.id);
                } else {
                  _selectedSectionIds.remove(section.id);
                }
              });
            },
            activeColor: const Color(0xFF655DD5),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
          const SizedBox(width: 8),
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xFF655DD5).withOpacity(0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: Text(
                section.code,
                style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF655DD5), fontSize: 11),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(section.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF1E293B))),
                if (section.description != null) ...[
                  const SizedBox(height: 2),
                  Text(section.description!, style: TextStyle(fontSize: 12, color: AppColors.slate400), maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ],
            ),
          ),
          _gradeActionButton(Icons.edit, () => _showSectionDialog(section)),
          const SizedBox(width: 4),
          _gradeActionButton(Icons.delete_outline, () => _confirmDeleteSection(section), isDelete: true),
        ],
      ),
    );
  }

  // ==================== EXAM TYPES TAB ====================
  Widget _buildExamTypesTab(BuildContext context, GradeLevelsState state) {
    final examTypes = state.filteredExamTypes;
    final allSelected = examTypes.isNotEmpty && examTypes.every((e) => _selectedExamTypeIds.contains(e.id));
    final someSelected = _selectedExamTypeIds.isNotEmpty && !allSelected;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.slate200),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF655DD5).withOpacity(0.05),
            blurRadius: 6,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              border: Border(bottom: BorderSide(color: AppColors.slate200)),
            ),
            child: Row(
              children: [
                Checkbox(
                  value: allSelected,
                  tristate: someSelected,
                  onChanged: examTypes.isEmpty ? null : (v) {
                    setState(() {
                      if (_selectedExamTypeIds.length == examTypes.length) {
                        _selectedExamTypeIds.clear();
                      } else {
                        _selectedExamTypeIds.addAll(examTypes.map((e) => e.id));
                      }
                    });
                  },
                  activeColor: const Color(0xFF655DD5),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: const Color(0xFF655DD5).withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Center(
                    child: Icon(Icons.description_outlined, color: Color(0xFF655DD5), size: 20),
                  ),
                ),
                const SizedBox(width: 12),
                const Text(
                  'Types d\'Examen',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A)),
                ),
                const SizedBox(width: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.slate200,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${examTypes.length} TYPES',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: AppColors.slate600, letterSpacing: 0.5),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: examTypes.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.description_outlined, size: 56, color: AppColors.slate300),
                        const SizedBox(height: 16),
                        Text('Aucun type d\'examen', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.slate500)),
                        const SizedBox(height: 8),
                        Text('Définissez les types d\'évaluations (Devoir, Composition, etc.).', style: TextStyle(fontSize: 13, color: AppColors.slate400)),
                        const SizedBox(height: 20),
                        InkWell(
                          onTap: () => _showExamTypeDialog(),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF655DD5),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.add, size: 18, color: Colors.white),
                                SizedBox(width: 8),
                                Text('Ajouter un type', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: examTypes.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (ctx, i) => _buildExamTypeCard(examTypes[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildExamTypeCard(ExamTypeModel examType) {
    final isSelected = _selectedExamTypeIds.contains(examType.id);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isSelected ? const Color(0xFF655DD5).withOpacity(0.04) : Colors.white,
        border: Border.all(color: isSelected ? const Color(0xFF655DD5).withOpacity(0.4) : AppColors.slate100),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Checkbox(
            value: isSelected,
            onChanged: (v) {
              setState(() {
                if (v == true) {
                  _selectedExamTypeIds.add(examType.id);
                } else {
                  _selectedExamTypeIds.remove(examType.id);
                }
              });
            },
            activeColor: const Color(0xFF655DD5),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
          const SizedBox(width: 8),
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xFF655DD5).withOpacity(0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: Text(
                examType.code,
                style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF655DD5), fontSize: 11),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(examType.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                if ((examType.nameAr != null && examType.nameAr!.isNotEmpty) ||
                    (examType.nameEn != null && examType.nameEn!.isNotEmpty))
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      [
                        if (examType.nameAr != null && examType.nameAr!.isNotEmpty) examType.nameAr!,
                        if (examType.nameEn != null && examType.nameEn!.isNotEmpty) examType.nameEn!,
                      ].join(' • '),
                      style: TextStyle(fontSize: 11.5, color: AppColors.slate500),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (examType.description != null && examType.description!.isNotEmpty)
                  Text(examType.description!, style: TextStyle(fontSize: 11.5, color: AppColors.slate400), maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          _gradeActionButton(Icons.edit, () => _showExamTypeDialog(examType)),
          const SizedBox(width: 4),
          _gradeActionButton(Icons.delete_outline, () => _confirmDeleteExamType(examType), isDelete: true),
        ],
      ),
    );
  }

  // ==================== SHARED ACTION BUTTON ====================
  Widget _gradeActionButton(IconData icon, VoidCallback onTap, {bool isDelete = false}) {
    final color = isDelete ? AppColors.error : AppColors.slate500;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      hoverColor: color.withOpacity(0.1),
      child: Container(
        width: 32,
        height: 32,
        alignment: Alignment.center,
        child: Icon(icon, size: 18, color: color),
      ),
    );
  }

  // ==================== AUTO-CODE GENERATION ====================
  String _generateCode(String name) {
    if (name.isEmpty) return '';

    // Remove common words and extract meaningful parts
    final cleaned = name
        .replaceAll(RegExp(r'[éèê]', caseSensitive: false), 'e')
        .replaceAll(RegExp(r'[àâ]', caseSensitive: false), 'a')
        .replaceAll(RegExp(r'[ûù]', caseSensitive: false), 'u')
        .replaceAll(RegExp(r'[îï]', caseSensitive: false), 'i')
        .replaceAll(RegExp(r'[ôö]', caseSensitive: false), 'o')
        .replaceAll(RegExp(r"[']"), ' ');

    // Split into words
    final words = cleaned
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();

    if (words.isEmpty) return '';

    // Check if first word is a number (like "7ème")
    final numMatch = RegExp(r'^(\d+)').firstMatch(words[0]);
    if (numMatch != null) {
      // For "7ème Année de Base" -> "7B", "1ère Année Secondaire" -> "1S"
      final number = numMatch.group(1)!;
      // Find the key word (Base, Secondaire, etc.)
      String suffix = '';
      for (final word in words) {
        final upper = word.toUpperCase();
        if (upper.startsWith('PRI')) {
          suffix = 'P'; // Primaire
          break;
        } else if (upper.startsWith('SEC') || upper.startsWith('LYC')) {
          suffix = 'S'; // Secondaire
          break;
        } else if (upper.startsWith('BAS') ||
            upper.startsWith('COL') ||
            upper.startsWith('MOY')) {
          suffix = 'B'; // Base/College
          break;
        }
      }
      if (suffix.isEmpty && words.length > 1) {
        suffix = words[1].substring(0, 1).toUpperCase();
      }
      return '$number$suffix';
    }

    // For section names like "Sciences Expérimentales" -> "SE"
    // Take first letter of each word (max 3 letters)
    final initials = words
        .where((w) => w.length > 2) // Skip small words like "de", "la"
        .take(3)
        .map((w) => w[0].toUpperCase())
        .join();

    return initials.isEmpty ? words[0].substring(0, 2).toUpperCase() : initials;
  }
  
  // Generate a unique code, appending a number if needed
  String _generateUniqueCode(String baseCode, Set<String> existingCodes, {String? excludeId}) {
    if (baseCode.isEmpty) return '';
    
    String code = baseCode.toUpperCase();
    if (!existingCodes.contains(code)) return code;
    
    // Try appending numbers
    for (int i = 2; i <= 99; i++) {
      final newCode = '$code$i';
      if (!existingCodes.contains(newCode)) return newCode;
    }
    
    return code; // Fallback
  }
  
  // Get all existing codes for validation
  Set<String> _getExistingGradeCodes({String? excludeId}) {
    final state = ref.read(gradeLevelsProvider).value;
    if (state == null) return {};
    return state.gradeLevels
        .where((g) => excludeId == null || g.id != excludeId)
        .map((g) => g.code.toUpperCase())
        .toSet();
  }
  
  Set<String> _getExistingSectionCodes({String? excludeId}) {
    final state = ref.read(gradeLevelsProvider).value;
    if (state == null) return {};
    return state.sections
        .where((s) => excludeId == null || s.id != excludeId)
        .map((s) => s.code.toUpperCase())
        .toSet();
  }
  
  Set<String> _getExistingExamTypeCodes({String? excludeId}) {
    final state = ref.read(gradeLevelsProvider).value;
    if (state == null) return {};
    return state.examTypes
        .where((e) => excludeId == null || e.id != excludeId)
        .map((e) => e.code.toUpperCase())
        .toSet();
  }

  // ==================== PREMIUM STYLED INPUT ====================
  Widget _styledField({
    required TextEditingController controller,
    required String label,
    String? hint,
    bool required = false,
    int maxLines = 1,
    TextInputType? keyboardType,
    Widget? suffixIcon,
    String? errorText,
    String? helperText,
    void Function(String)? onChanged,
    Color? fillColor,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RichText(
          text: TextSpan(
            text: label,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.slate600),
            children: required
                ? [const TextSpan(text: ' *', style: TextStyle(color: Color(0xFF655DD5)))]
                : [],
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          maxLines: maxLines,
          keyboardType: keyboardType,
          style: const TextStyle(fontSize: 14, color: Color(0xFF1E293B)),
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: AppColors.slate400, fontSize: 13),
            helperText: helperText,
            helperStyle: TextStyle(color: AppColors.success, fontSize: 11),
            errorText: errorText,
            suffixIcon: suffixIcon,
            filled: true,
            fillColor: fillColor ?? AppColors.slate100.withOpacity(0.5),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.slate200),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.slate200),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Color(0xFF655DD5), width: 1.5),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.error),
            ),
          ),
        ),
      ],
    );
  }

  Widget _styledDropdown<T>({
    required String label,
    required T? value,
    required List<DropdownMenuItem<T>> items,
    required void Function(T?) onChanged,
    String? hint,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.slate600)),
        const SizedBox(height: 6),
        Container(
          decoration: BoxDecoration(
            color: AppColors.slate100.withOpacity(0.5),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.slate200),
          ),
          child: DropdownButtonFormField<T>(
            value: value,
            isExpanded: true,
            decoration: InputDecoration(
              hintText: hint ?? 'Choisir un type...',
              hintStyle: TextStyle(color: AppColors.slate400, fontSize: 13),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              border: InputBorder.none,
            ),
            style: const TextStyle(fontSize: 14, color: Color(0xFF1E293B)),
            icon: Icon(Icons.expand_more, size: 20, color: AppColors.slate400),
            dropdownColor: Colors.white,
            borderRadius: BorderRadius.circular(12),
            items: items,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }

  Widget _dialogShell({
    required String title,
    required String subtitle,
    required BuildContext ctx,
    required List<Widget> children,
    required VoidCallback onSubmit,
    required String submitLabel,
    bool isEdit = false,
  }) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 80, vertical: 32),
      child: Container(
        width: 580,
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                      const SizedBox(height: 4),
                      Text(subtitle, style: TextStyle(fontSize: 13, color: AppColors.slate400)),
                    ],
                  ),
                ),
                InkWell(
                  onTap: () => Navigator.pop(ctx),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 32, height: 32,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      color: AppColors.slate100,
                    ),
                    child: Icon(Icons.close, size: 18, color: AppColors.slate500),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),

            // Fields
            ...children,

            const SizedBox(height: 24),
            // Footer
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 12,
                runSpacing: 8,
                children: [
                  SizedBox(
                    height: 40,
                    child: TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF6B7280),
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                      ),
                      child: const Text('Annuler', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  SizedBox(
                    height: 40,
                    child: ElevatedButton(
                      onPressed: onSubmit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF6D4CF6),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        elevation: 2,
                        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                      ),
                      child: Text(submitLabel),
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

  // ==================== DIALOGS ====================
  void _showAddDialog(String type) {
    switch (type) {
      case 'grade':
        _showGradeDialog();
        break;
      case 'section':
        _showSectionDialog();
        break;
      case 'exam':
        _showExamTypeDialog();
        break;
    }
  }

  void _showGradeDialog([GradeLevelModel? grade, String? initialLevelType]) {
    final currentState = ref.read(gradeLevelsProvider).value;
    final allSections = currentState?.sections ?? const <SectionModel>[];
    final existingGrades =
        currentState?.gradeLevels ?? const <GradeLevelModel>[];
    final existingCodesUpper =
        existingGrades.map((g) => g.code.toUpperCase()).toSet();

    final nameCtrl = TextEditingController(text: grade?.name ?? '');
    final descCtrl = TextEditingController(text: grade?.description ?? '');

    String levelType = grade?.levelType ??
        initialLevelType ??
        _filterLevelType ??
        'primaire';
    bool hasSections = grade?.hasSections ?? false;
    String? selectedPresetCode = grade?.code;
    int? presetOrder = grade?.orderIndex;
    Set<String> selectedSectionIds = grade != null
        ? grade.sections.map((s) => s.id).toSet()
        : <String>{};
    bool isSaving = false;

    void applyPreset(CycleNiveauPreset preset) {
      selectedPresetCode = preset.code;
      nameCtrl.text = preset.name;
      hasSections = preset.hasSections;
      presetOrder = preset.orderIndex;
      selectedSectionIds = preset.hasSections
          ? allSections.map((s) => s.id).toSet()
          : <String>{};
    }

    void selectDefaultPresetForCycle(String cycle) {
      final presets = EducationCyclePresets.forLevelType(cycle);
      if (presets.isEmpty) return;
      final preferred = presets.firstWhere(
        (p) => !existingCodesUpper.contains(p.code.toUpperCase()),
        orElse: () => presets.first,
      );
      applyPreset(preferred);
    }

    if (grade == null) {
      selectDefaultPresetForCycle(levelType);
    }

    final existingCodes = _getExistingGradeCodes(excludeId: grade?.id);

    _showBlurDialog(
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final cyclePresets = EducationCyclePresets.forLevelType(levelType);
          final selectedPresetMatchesName = selectedPresetCode != null &&
              cyclePresets.any(
                (p) =>
                    p.code == selectedPresetCode &&
                    p.name.trim().toLowerCase() ==
                        nameCtrl.text.trim().toLowerCase(),
              );
          final allSectionsSelected = allSections.isNotEmpty &&
              allSections.every((s) => selectedSectionIds.contains(s.id));

          return _dialogShell(
            ctx: ctx,
            title: grade == null ? 'Ajouter un Niveau' : 'Modifier le Niveau',
            subtitle: grade == null
                ? 'Choisissez le type d\'établissement et les niveaux correspondants.'
                : 'Modifiez les informations du niveau scolaire.',
            isEdit: grade != null,
            submitLabel:
                grade == null ? 'Enregistrer le niveau' : 'Enregistrer',
            onSubmit: () async {
              if (isSaving || nameCtrl.text.trim().isEmpty) return;
              isSaving = true;

              final trimmedName = nameCtrl.text.trim();
              final String resolvedCode;
              if (grade != null && grade.code.isNotEmpty) {
                resolvedCode = grade.code;
              } else if (selectedPresetMatchesName) {
                resolvedCode = selectedPresetCode!;
              } else {
                resolvedCode = _generateUniqueCode(
                  _generateCode(trimmedName),
                  existingCodes,
                );
              }

              final effectiveHasSections =
                  levelType == 'secondaire' && hasSections;
              final order = presetOrder ??
                  grade?.orderIndex ??
                  (existingGrades.length + 1);
              final newGrade = GradeLevelModel(
                id: grade?.id ?? '',
                name: trimmedName,
                code: resolvedCode.isEmpty ? 'NIV' : resolvedCode,
                levelType: levelType,
                hasSections: effectiveHasSections,
                orderIndex: order,
                description: descCtrl.text.trim().isEmpty
                    ? null
                    : descCtrl.text.trim(),
              );

              try {
                final notifier = ref.read(gradeLevelsProvider.notifier);
                final sectionPayload = effectiveHasSections
                    ? selectedSectionIds.toList()
                    : const <String>[];
                if (grade == null) {
                  await notifier.addGradeLevel(
                    newGrade,
                    sectionIds: sectionPayload,
                  );
                } else {
                  await notifier.updateGradeLevel(
                    grade.id,
                    newGrade,
                    sectionIds: sectionPayload,
                  );
                }
                if (ctx.mounted) Navigator.pop(ctx);
                _showSuccess(
                  grade == null ? 'Niveau ajouté' : 'Niveau modifié',
                );
              } catch (e) {
                isSaving = false;
                _showError(UserFriendlyError.format(e));
              }
            },
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 480),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _styledDropdown<String>(
                        label: 'Type d\'enseignement',
                        value: levelType,
                        hint: 'Choisir un type...',
                        items: EducationCyclePresets.cycleTypes
                            .map(
                              (c) => DropdownMenuItem(
                                value: c.value,
                                child: Text(c.label),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v == null) return;
                          setDialogState(() {
                            levelType = v;
                            if (grade == null) {
                              selectDefaultPresetForCycle(v);
                            } else if (v != 'secondaire') {
                              hasSections = false;
                              selectedSectionIds = {};
                            }
                          });
                        },
                      ),
                      const SizedBox(height: 14),
                      // Cascading preset selector matching chosen cycle
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.slate50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.slate200),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    EducationCyclePresets.cycleTypes
                                        .firstWhere(
                                          (c) => c.value == levelType,
                                          orElse: () =>
                                              EducationCyclePresets
                                                  .cycleTypes.first,
                                        )
                                        .subtitle,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.slate600,
                                    ),
                                  ),
                                ),
                                if (grade == null)
                                  TextButton.icon(
                                    onPressed: () async {
                                      try {
                                        await ref
                                            .read(gradeLevelsProvider.notifier)
                                            .ensureCyclePresets(
                                              levelType,
                                              allSectionIds: allSections
                                                  .map((s) => s.id)
                                                  .toList(),
                                            );
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        _showSuccess(
                                          'Tous les niveaux du cycle ont été configurés',
                                        );
                                      } catch (e) {
                                        _showError(UserFriendlyError.format(e));
                                      }
                                    },
                                    icon: const Icon(
                                      Icons.playlist_add_check_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      'Tout configurer (${cyclePresets.length})',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    style: TextButton.styleFrom(
                                      foregroundColor: const Color(0xFF655DD5),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: cyclePresets.map((preset) {
                                final isSelected =
                                    selectedPresetCode == preset.code;
                                final exists = existingCodesUpper.contains(
                                  preset.code.toUpperCase(),
                                );
                                return ChoiceChip(
                                  label: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(preset.shortLabel),
                                      if (exists) ...[
                                        const SizedBox(width: 4),
                                        Icon(
                                          Icons.check_circle,
                                          size: 13,
                                          color: isSelected
                                              ? const Color(0xFF655DD5)
                                              : AppColors.success,
                                        ),
                                      ],
                                    ],
                                  ),
                                  selected: isSelected,
                                  onSelected: (_) {
                                    setDialogState(() {
                                      applyPreset(preset);
                                    });
                                  },
                                  selectedColor:
                                      const Color(0xFF655DD5).withOpacity(0.14),
                                  backgroundColor: Colors.white,
                                  side: BorderSide(
                                    color: isSelected
                                        ? const Color(0xFF655DD5)
                                        : AppColors.slate200,
                                  ),
                                  labelStyle: TextStyle(
                                    fontSize: 12,
                                    fontWeight: isSelected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: isSelected
                                        ? const Color(0xFF655DD5)
                                        : AppColors.slate600,
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      _styledField(
                        controller: nameCtrl,
                        label: 'Nom',
                        hint: 'Ex: 1ère année primaire',
                        required: true,
                      ),
                      if (levelType == 'secondaire') ...[
                        const SizedBox(height: 12),
                        CheckboxListTile(
                          value: hasSections,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text(
                            'Comporte des filières (2ème, 3ème, Bac)',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1E293B),
                            ),
                          ),
                          activeColor: const Color(0xFF655DD5),
                          onChanged: (v) {
                            setDialogState(() {
                              hasSections = v ?? false;
                              if (hasSections && selectedSectionIds.isEmpty) {
                                selectedSectionIds =
                                    allSections.map((s) => s.id).toSet();
                              }
                            });
                          },
                        ),
                        if (hasSections && allSections.isNotEmpty) ...[
                          Row(
                            children: [
                              Text(
                                'Filières (${selectedSectionIds.length}/${allSections.length})',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.slate600,
                                ),
                              ),
                              const Spacer(),
                              TextButton(
                                onPressed: () {
                                  setDialogState(() {
                                    if (allSectionsSelected) {
                                      selectedSectionIds.clear();
                                    } else {
                                      selectedSectionIds =
                                          allSections.map((s) => s.id).toSet();
                                    }
                                  });
                                },
                                style: TextButton.styleFrom(
                                  foregroundColor: const Color(0xFF655DD5),
                                  visualDensity: VisualDensity.compact,
                                ),
                                child: Text(
                                  allSectionsSelected
                                      ? 'Tout désélectionner'
                                      : 'Toutes les filières',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: allSections.map((sec) {
                              final checked =
                                  selectedSectionIds.contains(sec.id);
                              return FilterChip(
                                label: Text(
                                  sec.name,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: checked
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: checked
                                        ? const Color(0xFF655DD5)
                                        : AppColors.slate600,
                                  ),
                                ),
                                selected: checked,
                                onSelected: (val) {
                                  setDialogState(() {
                                    if (val) {
                                      selectedSectionIds.add(sec.id);
                                    } else {
                                      selectedSectionIds.remove(sec.id);
                                    }
                                  });
                                },
                                selectedColor:
                                    const Color(0xFF655DD5).withOpacity(0.12),
                                checkmarkColor: const Color(0xFF655DD5),
                                backgroundColor: Colors.white,
                                side: BorderSide(
                                  color: checked
                                      ? const Color(0xFF655DD5)
                                      : AppColors.slate200,
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ],
                      const SizedBox(height: 16),
                      _styledField(
                        controller: descCtrl,
                        label: 'Description',
                        hint: 'Informations complémentaires sur ce niveau...',
                        maxLines: 2,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showSectionDialog([SectionModel? section]) {
    final nameCtrl = TextEditingController(text: section?.name);
    final codeCtrl = TextEditingController(text: section?.code);
    final descCtrl = TextEditingController(text: section?.description);
    String? codeError;
    
    final existingCodes = _getExistingSectionCodes(excludeId: section?.id);

    nameCtrl.addListener(() {
      if (section == null || codeCtrl.text.isEmpty ||
          codeCtrl.text == _generateCode(nameCtrl.text.substring(0, nameCtrl.text.length > 1 ? nameCtrl.text.length - 1 : 0))) {
        final baseCode = _generateCode(nameCtrl.text);
        codeCtrl.text = _generateUniqueCode(baseCode, existingCodes);
      }
    });

    _showBlurDialog(
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => _dialogShell(
          ctx: ctx,
          title: section == null ? 'Ajouter une Filière' : 'Modifier la Filière',
          subtitle: section == null
              ? 'Créez une nouvelle filière académique pour structurer le secondaire.'
              : 'Modifiez les informations de la filière.',
          isEdit: section != null,
          submitLabel: section == null ? 'Ajouter la filière' : 'Enregistrer',
          onSubmit: () async {
            if (nameCtrl.text.isEmpty || codeCtrl.text.isEmpty) return;
            // Block submit if code is a duplicate
            if (existingCodes.contains(codeCtrl.text.toUpperCase())) {
              setDialogState(() => codeError = 'Ce code existe déjà');
              return;
            }
            if (codeError != null) return;
            final newSection = SectionModel(
              id: section?.id ?? '',
              name: nameCtrl.text,
              code: codeCtrl.text,
              description: descCtrl.text.isEmpty ? null : descCtrl.text,
            );
            try {
              if (section == null) {
                await ref.read(gradeLevelsProvider.notifier).addSection(newSection);
              } else {
                await ref.read(gradeLevelsProvider.notifier).updateSection(section.id, newSection);
              }
              if (ctx.mounted) Navigator.pop(ctx);
              _showSuccess(section == null ? 'Filière ajoutée' : 'Filière modifiée');
            } catch (e) {
              _showError(UserFriendlyError.format(e));
            }
          },
          children: [
            _styledField(
              controller: nameCtrl,
              label: 'Nom',
              hint: 'Ex: Sciences Expérimentales',
              required: true,
            ),
            const SizedBox(height: 18),
            _styledField(
              controller: codeCtrl,
              label: 'Code',
              hint: 'Ex: SE',
              required: true,
              errorText: codeError,
              suffixIcon: Icon(Icons.auto_awesome, size: 16, color: const Color(0xFF655DD5).withOpacity(0.5)),
              onChanged: (v) {
                if (existingCodes.contains(v.toUpperCase())) {
                  setDialogState(() => codeError = 'Ce code existe déjà');
                } else {
                  setDialogState(() => codeError = null);
                }
              },
            ),
            const SizedBox(height: 18),
            _styledField(
              controller: descCtrl,
              label: 'Description',
              hint: 'Informations complémentaires sur cette filière...',
              maxLines: 3,
            ),
          ],
        ),
      ),
    );
  }

  void _showExamTypeDialog([ExamTypeModel? examType]) {
    final nameCtrl = TextEditingController(text: examType?.name);
    final nameArCtrl = TextEditingController(text: examType?.nameAr);
    final nameEnCtrl = TextEditingController(text: examType?.nameEn);
    final codeCtrl = TextEditingController(text: examType?.code);
    final descCtrl = TextEditingController(text: examType?.description);
    String? codeError;
    String? nameArError;
    
    final existingCodes = _getExistingExamTypeCodes(excludeId: examType?.id);

    nameCtrl.addListener(() {
      if (examType == null || codeCtrl.text.isEmpty ||
          codeCtrl.text == _generateCode(nameCtrl.text.substring(0, nameCtrl.text.length > 1 ? nameCtrl.text.length - 1 : 0))) {
        final baseCode = _generateCode(nameCtrl.text);
        codeCtrl.text = _generateUniqueCode(baseCode, existingCodes);
      }
    });

    _showBlurDialog(
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => _dialogShell(
          ctx: ctx,
          title: examType == null ? 'Ajouter un Type d\'Examen' : 'Modifier le Type d\'Examen',
          subtitle: examType == null
              ? 'Définissez un nouveau type d\'évaluation pour votre établissement.'
              : 'Modifiez les informations du type d\'examen.',
          isEdit: examType != null,
          submitLabel: examType == null ? 'Ajouter le type' : 'Enregistrer',
          onSubmit: () async {
            final nameTrimmed = nameCtrl.text.trim();
            final nameArTrimmed = nameArCtrl.text.trim();
            final codeTrimmed = codeCtrl.text.trim();
            if (nameArTrimmed.isEmpty) {
              setDialogState(() => nameArError = 'Le nom en arabe est obligatoire');
            }
            if (nameTrimmed.isEmpty || nameArTrimmed.isEmpty || codeTrimmed.isEmpty) {
              _showError('Le nom (français), le nom (arabe) et le code sont obligatoires');
              return;
            }
            // Block submit if code is a duplicate
            if (existingCodes.contains(codeTrimmed.toUpperCase())) {
              setDialogState(() => codeError = 'Ce code existe déjà');
              return;
            }
            if (codeError != null || nameArError != null) return;
            final newExamType = ExamTypeModel(
              id: examType?.id ?? '',
              schoolId: examType?.schoolId,
              name: nameTrimmed,
              nameAr: nameArTrimmed,
              nameEn: nameEnCtrl.text.trim().isEmpty ? null : nameEnCtrl.text.trim(),
              code: codeTrimmed.toUpperCase(),
              description: descCtrl.text.trim().isEmpty ? null : descCtrl.text.trim(),
            );
            try {
              if (examType == null) {
                await ref.read(gradeLevelsProvider.notifier).addExamType(newExamType);
              } else {
                await ref.read(gradeLevelsProvider.notifier).updateExamType(examType.id, newExamType);
              }
              if (ctx.mounted) Navigator.pop(ctx);
              _showSuccess(examType == null ? 'Type ajouté' : 'Type modifié');
            } catch (e) {
              _showError(UserFriendlyError.format(e));
            }
          },
          children: [
            _styledField(
              controller: nameCtrl,
              label: 'Nom (Français)',
              hint: 'Ex: Devoir, Composition, Lecture',
              required: true,
            ),
            const SizedBox(height: 14),
            _styledField(
              controller: nameArCtrl,
              label: 'Nom (Arabe)',
              hint: 'Ex: القراءة، التواصل الشفوي والمحفوظات',
              required: true,
              errorText: nameArError,
              onChanged: (v) {
                if (nameArError != null && v.trim().isNotEmpty) {
                  setDialogState(() => nameArError = null);
                }
              },
            ),
            const SizedBox(height: 14),
            _styledField(
              controller: nameEnCtrl,
              label: 'Nom (Anglais)',
              hint: 'Ex: Reading, Oral Communication',
            ),
            const SizedBox(height: 14),
            _styledField(
              controller: codeCtrl,
              label: 'Code',
              hint: 'Ex: DEV, COMP',
              required: true,
              errorText: codeError,
              suffixIcon: Icon(Icons.auto_awesome, size: 16, color: const Color(0xFF655DD5).withOpacity(0.5)),
              onChanged: (v) {
                if (existingCodes.contains(v.toUpperCase())) {
                  setDialogState(() => codeError = 'Ce code existe déjà');
                } else {
                  setDialogState(() => codeError = null);
                }
              },
            ),
            const SizedBox(height: 14),
            _styledField(
              controller: descCtrl,
              label: 'Description',
              hint: 'Informations complémentaires sur ce type d\'examen...',
              maxLines: 3,
            ),
          ],
        ),
      ),
    );
  }

  void _showAssignSectionDialog(GradeLevelModel grade, GradeLevelsState state) {
    final assignedIds = grade.sections.map((s) => s.id).toSet();
    final available = state.sections
        .where((s) => !assignedIds.contains(s.id))
        .toList();

    if (available.isEmpty) {
      _showError('Toutes les filières sont déjà assignées');
      return;
    }

    SectionModel? selectedSection = available.first;

    _showBlurDialog(
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => _dialogShell(
          title: 'Assigner une Filière',
          subtitle: 'Sélectionnez la filière à assigner au niveau ${grade.name}',
          ctx: ctx,
          submitLabel: 'Assigner',
          onSubmit: () async {
            if (selectedSection == null) return;
            try {
              await ref
                  .read(gradeLevelsProvider.notifier)
                  .assignSectionToGrade(grade.id, selectedSection!.id);
              if (ctx.mounted) Navigator.pop(ctx);
              _showSuccess('Filière assignée');
            } catch (e) {
              _showError(UserFriendlyError.format(e));
            }
          },
          children: [
            const Text(
              'FILIÈRES DISPONIBLES',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B),
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: available.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final section = available[index];
                  final isSelected = selectedSection?.id == section.id;
                  return InkWell(
                    onTap: () => setDialogState(() => selectedSection = section),
                    borderRadius: BorderRadius.circular(10),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: isSelected ? const Color(0xFF655DD5).withOpacity(0.06) : Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelected ? const Color(0xFF655DD5) : const Color(0xFFE2E8F0),
                          width: isSelected ? 1.5 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: isSelected ? const Color(0xFF655DD5).withOpacity(0.12) : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              Icons.account_tree_outlined,
                              size: 16,
                              color: isSelected ? const Color(0xFF655DD5) : const Color(0xFF64748B),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  section.name,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                                    color: const Color(0xFF0F172A),
                                  ),
                                ),
                                if (section.description != null && section.description!.isNotEmpty)
                                  Text(
                                    section.description!,
                                    style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: isSelected ? const Color(0xFF655DD5).withOpacity(0.1) : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: isSelected ? const Color(0xFF655DD5).withOpacity(0.3) : const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Text(
                              section.code,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: isSelected ? const Color(0xFF655DD5) : const Color(0xFF64748B),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            isSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                            size: 18,
                            color: isSelected ? const Color(0xFF655DD5) : const Color(0xFFCBD5E1),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _removeSectionFromGrade(String gradeId, String sectionId) async {
    try {
      await ref
          .read(gradeLevelsProvider.notifier)
          .removeSectionFromGrade(gradeId, sectionId);
      _showSuccess('Filière retirée');
    } catch (e) {
      _showError(UserFriendlyError.format(e));
    }
  }

  void _showConfirmDeleteDialog({
    required BuildContext context,
    required String itemType,
    required String itemName,
    required Future<void> Function() onConfirm,
  }) {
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
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.errorSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.warning_amber_rounded, color: AppColors.error, size: 18),
              ),
              const SizedBox(width: 12),
              Text('Supprimer $itemType ?', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Voulez-vous vraiment supprimer "$itemName" ?'),
              const SizedBox(height: 6),
              const Text(
                'Cette action est irréversible.',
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
                    child: const Text('Annuler', style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  height: 40,
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await onConfirm();
                    },
                    icon: const Icon(Icons.delete_outline, size: 16),
                    label: const Text('Supprimer', style: TextStyle(fontWeight: FontWeight.w700)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.error,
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

  void _showBulkDeleteDialog({
    required BuildContext context,
    required String itemType,
    required int count,
    required Future<void> Function() onConfirm,
  }) {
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
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.errorSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.warning_amber_rounded, color: AppColors.error, size: 18),
              ),
              const SizedBox(width: 12),
              const Text('Supprimer en masse ?', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Voulez-vous vraiment supprimer $count $itemType ?'),
              const SizedBox(height: 6),
              const Text(
                'Cette action est irréversible.',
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
                    child: const Text('Annuler', style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  height: 40,
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await onConfirm();
                    },
                    icon: const Icon(Icons.delete_outline, size: 16),
                    label: const Text('Supprimer', style: TextStyle(fontWeight: FontWeight.w700)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.error,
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

  void _confirmDeleteGrade(GradeLevelModel grade) {
    _showConfirmDeleteDialog(
      context: context,
      itemType: 'niveau',
      itemName: grade.name,
      onConfirm: () async {
        try {
          await ref.read(gradeLevelsProvider.notifier).deleteGradeLevel(grade.id);
          _showSuccess('Niveau "${grade.name}" supprimé');
          ref.read(undoRedoProvider.notifier).recordAction(
            AppAction(
              scope: 'grade_levels',
              title: 'Suppression niveau',
              description: 'Suppression du niveau "${grade.name}"',
              undo: (r) async {
                final schoolId = r.read(authTenantProvider).schoolId;
                await SchoolNiveauxScope.recordAddedNiveau(
                  schoolId,
                  id: grade.id,
                  code: grade.code,
                );
                r.invalidate(curriculumProvider);
                r.invalidate(gradeLevelsProvider);
              },
              redo: (r) async {
                await r.read(gradeLevelsProvider.notifier).deleteGradeLevel(grade.id);
              },
            ),
          );
        } catch (e) {
          _showError(UserFriendlyError.format(e));
        }
      },
    );
  }

  void _confirmDeleteSection(SectionModel section) {
    _showConfirmDeleteDialog(
      context: context,
      itemType: 'filière',
      itemName: section.name,
      onConfirm: () async {
        final actionSchoolId = ref.read(authTenantProvider).schoolId;
        if (actionSchoolId == null || actionSchoolId.isEmpty) {
          _showError('Établissement non disponible');
          return;
        }
        try {
          await ref.read(gradeLevelsProvider.notifier).deleteSection(section.id);
          _showSuccess('Filière "${section.name}" supprimée');
          ref.read(undoRedoProvider.notifier).recordAction(
            AppAction(
              scope: 'grade_levels',
              title: 'Suppression filière',
              description: 'Suppression de la filière "${section.name}"',
              undo: (r) async {
                if (r.read(authTenantProvider).schoolId != actionSchoolId) return;
                await SupabaseConfig.adminClient
                    .from('sections')
                    .update({'is_active': true})
                    .eq('id', section.id);
                r.invalidate(gradeLevelsProvider);
              },
              redo: (r) async {
                if (r.read(authTenantProvider).schoolId != actionSchoolId) return;
                await r.read(gradeLevelsProvider.notifier).deleteSection(section.id);
              },
            ),
          );
        } catch (e) {
          _showError(UserFriendlyError.format(e));
        }
      },
    );
  }

  void _confirmDeleteExamType(ExamTypeModel examType) {
    _showConfirmDeleteDialog(
      context: context,
      itemType: 'type d\'examen',
      itemName: examType.name,
      onConfirm: () async {
        final actionSchoolId = ref.read(authTenantProvider).schoolId;
        if (actionSchoolId == null || actionSchoolId.isEmpty) {
          _showError('Établissement non disponible');
          return;
        }
        try {
          await ref.read(gradeLevelsProvider.notifier).deleteExamType(examType.id);
          _showSuccess('Type d\'examen "${examType.name}" supprimé');
          ref.read(undoRedoProvider.notifier).recordAction(
            AppAction(
              scope: 'grade_levels',
              title: 'Suppression type d\'examen',
              description: 'Suppression du type d\'examen "${examType.name}"',
              undo: (r) async {
                if (r.read(authTenantProvider).schoolId != actionSchoolId) return;
                await SupabaseConfig.adminClient
                    .from('exam_types')
                    .update({'is_active': true})
                    .eq('id', examType.id)
                    .eq('school_id', actionSchoolId);
                r.invalidate(gradeLevelsProvider);
              },
              redo: (r) async {
                if (r.read(authTenantProvider).schoolId != actionSchoolId) return;
                await r.read(gradeLevelsProvider.notifier).deleteExamType(examType.id);
              },
            ),
          );
        } catch (e) {
          _showError(UserFriendlyError.format(e));
        }
      },
    );
  }

  void _confirmBulkDeleteSections() {
    final count = _selectedSectionIds.length;
    final idsToDelete = _selectedSectionIds.toList();
    final allSections = ref.read(gradeLevelsProvider).value?.sections ?? [];
    final selectedNames = allSections
        .where((s) => idsToDelete.contains(s.id))
        .map((s) => s.name)
        .where((n) => n.isNotEmpty)
        .toList();
    final namesStr = selectedNames.isEmpty
        ? '$count filière(s)'
        : (selectedNames.length == 1
            ? '"${selectedNames.first}"'
            : (selectedNames.length <= 3
                ? selectedNames.map((n) => '"$n"').join(', ')
                : '${selectedNames.take(2).map((n) => '"$n"').join(', ')} et ${selectedNames.length - 2} autres'));

    _showBulkDeleteDialog(
      context: context,
      itemType: 'filière(s)',
      count: count,
      onConfirm: () async {
        final actionSchoolId = ref.read(authTenantProvider).schoolId;
        if (actionSchoolId == null || actionSchoolId.isEmpty) {
          _showError('Établissement non disponible');
          return;
        }
        setState(() => _selectedSectionIds.clear());
        try {
          await ref.read(gradeLevelsProvider.notifier).deleteSections(idsToDelete);
          _showSuccess('Filière${count > 1 ? 's' : ''} $namesStr supprimée${count > 1 ? 's' : ''}');
          ref.read(undoRedoProvider.notifier).recordAction(
            AppAction(
              scope: 'grade_levels',
              title: 'Suppression en masse filières',
              description: 'Suppression de $namesStr',
              undo: (r) async {
                if (r.read(authTenantProvider).schoolId != actionSchoolId) return;
                await SupabaseConfig.adminClient
                    .from('sections')
                    .update({'is_active': true})
                    .inFilter('id', idsToDelete);
                r.invalidate(gradeLevelsProvider);
              },
              redo: (r) async {
                if (r.read(authTenantProvider).schoolId != actionSchoolId) return;
                await r.read(gradeLevelsProvider.notifier).deleteSections(idsToDelete);
              },
            ),
          );
        } catch (e) {
          _showError(UserFriendlyError.format(e));
        }
      },
    );
  }

  void _confirmBulkDeleteExamTypes() {
    final count = _selectedExamTypeIds.length;
    final idsToDelete = _selectedExamTypeIds.toList();
    final allExamTypes = ref.read(gradeLevelsProvider).value?.examTypes ?? [];
    final selectedNames = allExamTypes
        .where((e) => idsToDelete.contains(e.id))
        .map((e) => e.name)
        .where((n) => n.isNotEmpty)
        .toList();
    final namesStr = selectedNames.isEmpty
        ? '$count type(s) d\'examen'
        : (selectedNames.length == 1
            ? '"${selectedNames.first}"'
            : (selectedNames.length <= 3
                ? selectedNames.map((n) => '"$n"').join(', ')
                : '${selectedNames.take(2).map((n) => '"$n"').join(', ')} et ${selectedNames.length - 2} autres'));

    _showBulkDeleteDialog(
      context: context,
      itemType: 'type(s) d\'examen',
      count: count,
      onConfirm: () async {
        final actionSchoolId = ref.read(authTenantProvider).schoolId;
        if (actionSchoolId == null || actionSchoolId.isEmpty) {
          _showError('Établissement non disponible');
          return;
        }
        setState(() => _selectedExamTypeIds.clear());
        try {
          await ref.read(gradeLevelsProvider.notifier).deleteExamTypes(idsToDelete);
          _showSuccess('Type${count > 1 ? 's' : ''} d\'examen $namesStr supprimé${count > 1 ? 's' : ''}');
          ref.read(undoRedoProvider.notifier).recordAction(
            AppAction(
              scope: 'grade_levels',
              title: 'Suppression en masse types d\'examen',
              description: 'Suppression de $namesStr',
              undo: (r) async {
                if (r.read(authTenantProvider).schoolId != actionSchoolId) return;
                await SupabaseConfig.adminClient
                    .from('exam_types')
                    .update({'is_active': true})
                    .eq('school_id', actionSchoolId)
                    .inFilter('id', idsToDelete);
                r.invalidate(gradeLevelsProvider);
              },
              redo: (r) async {
                if (r.read(authTenantProvider).schoolId != actionSchoolId) return;
                await r.read(gradeLevelsProvider.notifier).deleteExamTypes(idsToDelete);
              },
            ),
          );
        } catch (e) {
          _showError(UserFriendlyError.format(e));
        }
      },
    );
  }

  Widget _buildFloatingSelectionBar({
    required int count,
    required VoidCallback onDelete,
    required VoidCallback onClear,
  }) {
    return Material(
      elevation: 12,
      borderRadius: BorderRadius.circular(10),
      color: const Color(0xFF111827),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                border: Border(right: BorderSide(color: Colors.white.withOpacity(0.15))),
              ),
              child: Row(
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: const Color(0xFF655DD5),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Center(
                      child: Text(
                        '$count',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'Sélectionnés',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
            InkWell(
              onTap: onDelete,
              borderRadius: BorderRadius.circular(8),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.delete_outline, size: 16, color: Color(0xFFFCA5A5)),
                    SizedBox(width: 6),
                    Text('Supprimer', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Color(0xFFFCA5A5))),
                  ],
                ),
              ),
            ),
            Container(
              margin: const EdgeInsets.only(left: 4),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: Colors.white.withOpacity(0.15))),
              ),
              child: IconButton(
                icon: const Icon(Icons.close, size: 16, color: Colors.white60),
                onPressed: onClear,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==================== BLUR DIALOG HELPER ====================
  Future<T?> _showBlurDialog<T>({required Widget Function(BuildContext) builder}) {
    return showDialog<T>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.08),
      builder: (ctx) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: builder(ctx),
      ),
    );
  }

  void _showSuccess(String msg) {
    if (mounted) FeedbackPill.showSuccess(context, msg);
  }

  void _showError(String msg) {
    if (mounted) FeedbackPill.showError(context, msg);
  }

  // ==================== FILTER PANEL ====================
  Widget _buildFilterPanel(GradeLevelsState? state) {
    final allGrades = state?.gradeLevels ?? [];
    final sections = state?.sections ?? [];
    final examTypes = state?.examTypes ?? [];

    return Material(
      elevation: 16,
      shadowColor: Colors.black.withOpacity(0.15),
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(left: BorderSide(color: Color(0xFFE2E8F0))),
        ),
        child: Column(
          children: [
            // ─── Header ───
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFF655DD5).withOpacity(0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Center(
                      child: Icon(Icons.tune, color: Color(0xFF655DD5), size: 20),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Text(
                    'Filtres',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                  ),
                  const Spacer(),
                  InkWell(
                    onTap: () => setState(() => _showFilterPanel = false),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 32, height: 32,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        color: AppColors.slate100,
                      ),
                      child: Icon(Icons.close, size: 18, color: AppColors.slate500),
                    ),
                  ),
                ],
              ),
            ),

            // ─── Filters body ───
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // TYPE D'ENSEIGNEMENT dropdown
                    _filterLabel('Type d\'enseignement'),
                    const SizedBox(height: 8),
                    _filterDropdown<String?>(
                      value: _filterLevelType,
                      hint: 'Tous les types',
                      items: [
                        const DropdownMenuItem(
                          value: null,
                          child: Text('Tous les types'),
                        ),
                        ...EducationCyclePresets.cycleTypes.map(
                          (c) => DropdownMenuItem(
                            value: c.value,
                            child: Text(c.label),
                          ),
                        ),
                      ],
                      onChanged: (v) => setState(() {
                        _filterLevelType = v;
                        _filterGradeId = null;
                        if (v != null && v != 'secondaire') {
                          _filterSectionId = null;
                        }
                      }),
                    ),

                    const SizedBox(height: 20),

                    // NIVEAU dropdown (cascaded by selected Type d'enseignement)
                    _filterLabel('Niveau'),
                    const SizedBox(height: 8),
                    Builder(
                      builder: (_) {
                        final cycleGrades = _filterLevelType == null
                            ? allGrades
                            : allGrades
                                .where((g) => g.levelType == _filterLevelType)
                                .toList();
                        final effectiveGradeId = cycleGrades.any(
                                (g) => g.id == _filterGradeId,
                              )
                            ? _filterGradeId
                            : null;
                        return _filterDropdown<String?>(
                          value: effectiveGradeId,
                          hint: 'Tous les niveaux',
                          items: [
                            const DropdownMenuItem(
                              value: null,
                              child: Text('Tous les niveaux'),
                            ),
                            ...cycleGrades.map(
                              (g) => DropdownMenuItem(
                                value: g.id,
                                child: Text(g.name),
                              ),
                            ),
                          ],
                          onChanged: (v) => setState(() {
                            _filterGradeId = v;
                            _filterSectionId = null;
                          }),
                        );
                      },
                    ),

                    const SizedBox(height: 20),

                    // FILIÈRE dropdown
                    _filterLabel('Filière'),
                    const SizedBox(height: 8),
                    _filterDropdown<String?>(
                      value: _filterSectionId,
                      hint: 'Toutes les filières',
                      items: [
                        const DropdownMenuItem(value: null, child: Text('Toutes les filières')),
                        ...sections.map((s) => DropdownMenuItem(
                          value: s.id,
                          child: Text(s.name),
                        )),
                      ],
                      onChanged: (v) => setState(() => _filterSectionId = v),
                    ),

                    const SizedBox(height: 20),

                    // TYPE D'EXAMEN dropdown
                    _filterLabel('Type d\'examen'),
                    const SizedBox(height: 8),
                    _filterDropdown<String?>(
                      value: _filterExamTypeId,
                      hint: 'Tous les types',
                      items: [
                        const DropdownMenuItem(value: null, child: Text('Tous les types')),
                        ...examTypes.map((e) => DropdownMenuItem(
                          value: e.id,
                          child: Text(e.name),
                        )),
                      ],
                      onChanged: (v) => setState(() => _filterExamTypeId = v),
                    ),
                  ],
                ),
              ),
            ),

            // ─── Footer buttons ───
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0xFFE5E7EB))),
                color: Color(0xFFFAFAFB),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton(
                        onPressed: () => setState(() {
                          _filterLevelType = null;
                          _filterGradeId = null;
                          _filterSectionId = null;
                          _filterExamTypeId = null;
                        }),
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
                        color: const Color(0xFF655DD5),
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF655DD5).withOpacity(0.3),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () {
                            setState(() => _showFilterPanel = false);
                          },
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

  Widget _filterLabel(String text) {
    return Text(
      text.toUpperCase(),
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: AppColors.textTertiary,
        letterSpacing: 1.0,
      ),
    );
  }

  Widget _filterDropdown<T>({
    required T value,
    required String hint,
    required List<DropdownMenuItem<T>> items,
    required void Function(T?)? onChanged,
  }) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: onChanged == null ? AppColors.slate100.withOpacity(0.5) : AppColors.slate50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          hint: Text(hint, style: const TextStyle(fontSize: 13, color: AppColors.textTertiary)),
          isExpanded: true,
          style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
          items: items,
          onChanged: onChanged,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          borderRadius: BorderRadius.circular(8),
          dropdownColor: Colors.white,
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.textTertiary),
        ),
      ),
    );
  }

  // ==================== CLASS MANAGEMENT ====================
  void _showClassDialog(GradeLevelModel grade, GradeLevelsState state) {
    final existingClassNames = <String>{
      for (final g in state.gradeLevels)
        for (final c in g.classes) c.name,
      for (final c
          in ref.read(classesProvider).asData?.value.classes ?? const [])
        c.name,
    };

    // For secondaire levels with sections (2S, 3S, 4S), sections are required
    final availableSections = grade.levelType == 'secondaire'
        ? grade.sections
        : <SectionModel>[];

    String? selectedSectionId;
    bool autoGenerateName = true;
    String? nameError;

    String computeAutoName(String? sectionId) {
      String? sectionCode;
      if (sectionId != null) {
        final section = availableSections.firstWhere(
          (s) => s.id == sectionId,
          orElse: () => SectionModel(id: '', name: '', code: ''),
        );
        if (section.id.isNotEmpty) sectionCode = section.code;
      }
      return ClassNameHelper.generateNextClassName(
        gradeCode: grade.code,
        sectionCode: sectionCode,
        existingNames: existingClassNames,
      );
    }

    final nameCtrl = TextEditingController(
      text: computeAutoName(selectedSectionId),
    );

    _showBlurDialog(
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => _dialogShell(
          ctx: ctx,
          title: 'Nouvelle Classe',
          subtitle: 'Ajouter une nouvelle classe pour ${grade.name}.',
          submitLabel: 'Créer la classe',
          onSubmit: () async {
            final trimmedName = nameCtrl.text.trim();
            if (trimmedName.isEmpty) {
              setDialogState(() => nameError = 'Le nom est requis');
              return;
            }
            if (ClassNameHelper.isDuplicateName(trimmedName, existingClassNames)) {
              setDialogState(() => nameError = 'Ce nom de classe existe déjà');
              return;
            }
            if (grade.levelType == 'secondaire' &&
                grade.hasSections &&
                availableSections.isNotEmpty &&
                selectedSectionId == null) {
              _showError('La filière est requise pour ce niveau');
              return;
            }
            try {
              await ref
                  .read(gradeLevelsProvider.notifier)
                  .addClass(
                    name: trimmedName,
                    gradeLevelId: grade.id,
                    sectionId: selectedSectionId,
                  );
              ref.invalidate(classesProvider);
              if (ctx.mounted) Navigator.pop(ctx);
              _showSuccess('Classe "$trimmedName" créée');
            } catch (e) {
              _showError(UserFriendlyError.format(e));
            }
          },
          children: [
            _styledField(
              controller: nameCtrl,
              label: 'Nom de la classe',
              hint: 'Ex: ${grade.code}-1',
              required: true,
              errorText: nameError,
              suffixIcon: Tooltip(
                message: autoGenerateName
                    ? 'Nom auto-généré (modifiable)'
                    : 'Revenir au nom auto-généré',
                child: IconButton(
                  icon: Icon(
                    autoGenerateName ? Icons.auto_awesome : Icons.edit,
                    color: autoGenerateName
                        ? const Color(0xFF655DD5)
                        : AppColors.slate300,
                    size: 18,
                  ),
                  onPressed: () {
                    setDialogState(() {
                      autoGenerateName = !autoGenerateName;
                      if (autoGenerateName) {
                        nameCtrl.text = computeAutoName(selectedSectionId);
                        nameError = null;
                      }
                    });
                  },
                ),
              ),
              onChanged: (v) {
                setDialogState(() {
                  if (v.isNotEmpty && autoGenerateName) {
                    autoGenerateName = false;
                  }
                  if (ClassNameHelper.isDuplicateName(v, existingClassNames)) {
                    nameError = 'Ce nom de classe existe déjà';
                  } else if (nameError != null) {
                    nameError = null;
                  }
                });
              },
            ),
            if (availableSections.isNotEmpty) ...[
              const SizedBox(height: 16),
              _styledDropdown<String>(
                label: 'Filière',
                value: selectedSectionId,
                hint: 'Sélectionner une filière...',
                items: availableSections
                    .map((s) => DropdownMenuItem(value: s.id, child: Text(s.name)))
                    .toList(),
                onChanged: (v) => setDialogState(() {
                  selectedSectionId = v;
                  if (autoGenerateName) {
                    nameCtrl.text = computeAutoName(v);
                    nameError = null;
                  }
                }),
              ),
            ] else if (grade.levelType == 'secondaire' && grade.hasSections) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.accentSoft,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.accentSoft),
                ),
                child: Row(
                  children: [
                    Icon(Icons.warning_amber, color: AppColors.accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Aucune filière n\'est assignée à ce niveau. Veuillez d\'abord assigner des filières.',
                        style: TextStyle(color: AppColors.accent, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ==================== HOVERABLE GRADE ROW ====================
class _HoverableGradeRow extends StatefulWidget {
  final GradeLevelModel grade;
  final GradeLevelsState state;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onAddClass;
  final void Function(ClassSummary) onClassTap;
  final VoidCallback onAssignSection;
  final void Function(String sectionId) onRemoveSection;

  const _HoverableGradeRow({
    super.key,
    required this.grade,
    required this.state,
    required this.onEdit,
    required this.onDelete,
    required this.onAddClass,
    required this.onClassTap,
    required this.onAssignSection,
    required this.onRemoveSection,
  });

  @override
  State<_HoverableGradeRow> createState() => _HoverableGradeRowState();
}

class _HoverableGradeRowState extends State<_HoverableGradeRow> {
  String? _selectedSectionId;

  @override
  Widget build(BuildContext context) {
    final grade = widget.grade;
    // Filter classes by selected filière
    final displayedClasses = _selectedSectionId != null
        ? grade.classes.where((c) => c.sectionId == _selectedSectionId).toList()
        : grade.classes;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.slate100),
        borderRadius: BorderRadius.circular(12),
        color: Colors.transparent,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Title + action buttons
          Row(
            children: [
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(
                      grade.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    Text(
                      '• ${grade.classCount} classes, ${grade.studentCount} élèves',
                      style: TextStyle(fontSize: 12, color: AppColors.slate400),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _actionButton(Icons.edit, widget.onEdit),
                  const SizedBox(width: 4),
                  _actionButton(Icons.delete_outline, widget.onDelete, isDelete: true),
                ],
              ),
            ],
          ),
          // Filières (for secondaire levels with sections: 2ème, 3ème, Bac)
          if (grade.levelType == 'secondaire' &&
              (grade.hasSections || grade.sections.isNotEmpty)) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  'FILIÈRES',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: AppColors.slate400,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(width: 12),
                if (grade.sections.isEmpty)
                  InkWell(
                    onTap: widget.onAssignSection,
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        border: Border.all(color: const Color(0xFF655DD5).withOpacity(0.3), style: BorderStyle.solid),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        '+ Assigner',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF655DD5)),
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        ...grade.sections.map((section) {
                          final isSelected = _selectedSectionId == section.id;
                          return InkWell(
                            onTap: () => setState(() {
                              _selectedSectionId = isSelected ? null : section.id;
                            }),
                            borderRadius: BorderRadius.circular(4),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? const Color(0xFF655DD5).withOpacity(0.12)
                                    : AppColors.slate100,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: isSelected
                                      ? const Color(0xFF655DD5).withOpacity(0.4)
                                      : AppColors.slate200,
                                ),
                              ),
                              child: Text(
                                section.name,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: isSelected ? const Color(0xFF655DD5) : AppColors.slate500,
                                ),
                              ),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          // Class pills
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ...displayedClasses.map((cls) => _classPill(cls)),
              _addClassButton(),
            ],
          ),
        ],
      ),
    );
  }

  Widget _actionButton(IconData icon, VoidCallback onTap, {bool isDelete = false}) {
    final color = isDelete ? AppColors.error : AppColors.slate500;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      hoverColor: color.withOpacity(0.1),
      child: Container(
        width: 32,
        height: 32,
        alignment: Alignment.center,
        child: Icon(icon, size: 18, color: color),
      ),
    );
  }

  Widget _classPill(ClassSummary cls) {
    return InkWell(
      onTap: () => widget.onClassTap(cls),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.slate200),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.04),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              cls.name,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.slate600),
            ),
            if (cls.studentCount > 0) ...[
              const SizedBox(width: 4),
              Text(
                '(${cls.studentCount})',
                style: TextStyle(fontSize: 10, color: AppColors.slate400),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _addClassButton() {
    return InkWell(
      onTap: widget.onAddClass,
      borderRadius: BorderRadius.circular(8),
      hoverColor: const Color(0xFF655DD5).withOpacity(0.05),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: const Color(0xFF655DD5).withOpacity(0.4),
          ),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add, size: 14, color: Color(0xFF655DD5)),
            SizedBox(width: 4),
            Text(
              'Nouvelle classe',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Color(0xFF655DD5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
