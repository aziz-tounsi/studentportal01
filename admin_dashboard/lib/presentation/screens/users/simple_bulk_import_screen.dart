import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import 'package:excel/excel.dart' hide Border, TextSpan, BorderStyle;
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/school_context.dart';
import '../../../core/config/supabase_config.dart';
import '../../../core/services/web_export_helper.dart';
import '../../../data/services/user_management_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/csv_helper.dart';
import '../../../core/utils/error_messages.dart';
import '../../../core/utils/niveau_helper.dart';
import '../../../core/utils/school_niveaux_scope.dart';
import '../../providers/auth_provider.dart';
import '../../providers/users_provider.dart';
import '../../widgets/ios_loader.dart';

/// Simple bulk import screen - styled with Users UI kit and rendered inline inside Users
class SimpleBulkImportScreen extends ConsumerStatefulWidget {
  final VoidCallback? onBack;

  const SimpleBulkImportScreen({
    super.key,
    this.onBack,
  });

  @override
  ConsumerState<SimpleBulkImportScreen> createState() =>
      _SimpleBulkImportScreenState();
}

class _SimpleBulkImportScreenState
    extends ConsumerState<SimpleBulkImportScreen> {
  List<Map<String, String>> _parsedUsers = [];
  List<Map<String, String>> _createdUsers = [];
  List<String> _errors = [];
  bool _isLoading = false;
  bool _isImporting = false;
  String _status = '';
  int _successCount = 0;
  int _failCount = 0;

  // Available classes/niveaux/sections for active school
  List<Map<String, dynamic>> _availableClasses = [];
  Map<String, String> _classIdByName = {}; // Map class name to ID
  Map<String, List<String>> _classesByNiveau = {}; // Map niveau code to class IDs
  List<Map<String, dynamic>> _availableNiveaux = [];
  List<Map<String, dynamic>> _availableSections = [];
  String? _loadedSchoolId;

  @override
  void initState() {
    super.initState();
    _loadClasses();
  }

  Future<void> _loadClasses() async {
    try {
      final supabase = Supabase.instance.client;
      final currentUserId = supabase.auth.currentUser?.id;
      if (currentUserId == null) {
        debugPrint('BulkImport: No current user');
        return;
      }

      final schoolId = await SchoolContext.resolveForWidget(supabase, ref);
      _loadedSchoolId = schoolId;
      debugPrint('BulkImport: School ID = $schoolId');

      if (schoolId == null || schoolId.isEmpty) {
        debugPrint('BulkImport: No school ID for user');
        return;
      }

      List<dynamic> classesResp;
      try {
        classesResp = await supabase
            .from('classes')
            .select('id, name, niveau_id, section_id, niveaux(id, code, name, cycle), sections(id, code, name)')
            .eq('school_id', schoolId)
            .order('name');
      } catch (e) {
        debugPrint('BulkImport: Join query failed, trying simple query: $e');
        classesResp = await supabase
            .from('classes')
            .select('id, name, niveau_id, section_id')
            .eq('school_id', schoolId)
            .order('name');
      }

      final results = await Future.wait<dynamic>([
        supabase
            .from('niveaux')
            .select('id, code, name, cycle, display_order')
            .order('display_order'),
        supabase
            .from('sections')
            .select('id, code, name')
            .order('name'),
        SchoolNiveauxScope.loadSignal(supabase, schoolId),
      ]);

      final classes = List<Map<String, dynamic>>.from(classesResp);
      final rawNiveaux = List<Map<String, dynamic>>.from(results[0] as List);
      final allSections = List<Map<String, dynamic>>.from(results[1] as List);
      final signal = results[2] as SchoolNiveauxSignal;

      final niveaux = SchoolNiveauxScope.filterRawNiveaux(rawNiveaux, signal)
        ..sort((a, b) {
          final sortA = getNiveauSortOrder(
            a['name']?.toString() ?? a['code']?.toString(),
          );
          final sortB = getNiveauSortOrder(
            b['name']?.toString() ?? b['code']?.toString(),
          );
          if (sortA != sortB) return sortA.compareTo(sortB);
          return (a['display_order'] as int? ?? 999)
              .compareTo(b['display_order'] as int? ?? 999);
        });

      // Build niveau lookup by ID
      final niveauById = <String, Map<String, dynamic>>{};
      for (final n in niveaux) {
        niveauById[n['id'] as String] = n;
      }

      // Build class lookup maps
      final classIdByName = <String, String>{};
      final classesByNiveau = <String, List<String>>{};

      for (final c in classes) {
        final name = (c['name'] as String).toLowerCase();
        final id = c['id'] as String;
        classIdByName[name] = id;

        Map<String, dynamic>? niveauInfo = c['niveaux'] as Map<String, dynamic>?;
        if (niveauInfo == null && c['niveau_id'] != null) {
          niveauInfo = niveauById[c['niveau_id'] as String];
        }

        if (niveauInfo != null) {
          final niveauCode = niveauInfo['code'] as String? ?? '';
          classesByNiveau
              .putIfAbsent(niveauCode.toLowerCase(), () => [])
              .add(id);
        }
      }

      if (!mounted) return;
      setState(() {
        _availableClasses = classes;
        _classIdByName = classIdByName;
        _classesByNiveau = classesByNiveau;
        _availableNiveaux = niveaux;
        _availableSections = allSections;
      });

      debugPrint('BulkImport: CLASS NAMES AVAILABLE:');
      for (final entry in classIdByName.entries) {
        debugPrint('  - "${entry.key}" -> ${entry.value}');
      }
    } catch (e, stack) {
      debugPrint('Error loading classes: $e');
      debugPrint('Stack: $stack');
    }
  }

  void _handleBack() {
    if (widget.onBack != null) {
      widget.onBack!();
    } else if (Navigator.canPop(context)) {
      Navigator.pop(context);
    } else {
      context.go('/users');
    }
  }

  BoxDecoration _kitCardDecoration() {
    return BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFFE9EAF2)),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.02),
          blurRadius: 8,
          offset: const Offset(0, 2),
        ),
      ],
    );
  }

  Widget _buildStepBadge(String number) {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: const Color(0xFFF5F3FF),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: const Color(0xFF655DD5).withValues(alpha: 0.2),
        ),
      ),
      child: Center(
        child: Text(
          number,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            color: Color(0xFF655DD5),
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  Widget _buildBackIconButton() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: _handleBack,
          child: const Padding(
            padding: EdgeInsets.all(10),
            child: Icon(
              Icons.arrow_back_rounded,
              size: 20,
              color: AppColors.slate600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE9EAF2))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _buildBackIconButton(),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Importation en Masse',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111827),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Ajoutez plusieurs utilisateurs simultanément depuis un fichier Excel (.xlsx) ou CSV',
                  style: TextStyle(fontSize: 13, color: Colors.grey.shade500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AuthTenantKey>(authTenantProvider, (prev, next) {
      if (prev?.schoolId != next.schoolId) {
        setState(() {
          _availableClasses = [];
          _classIdByName = {};
          _classesByNiveau = {};
          _availableNiveaux = [];
          _availableSections = [];
          _parsedUsers = [];
          _createdUsers = [];
          _errors = [];
          _status = '';
        });
        _loadClasses();
      }
    });
    final content = Container(
      color: AppColors.background,
      child: Column(
        children: [
          _buildHeader(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final isCompact = constraints.maxWidth < 880;
                      if (isCompact) {
                        return Column(
                          children: [
                            _buildStep1Card(),
                            const SizedBox(height: 20),
                            _buildStep2Card(),
                            const SizedBox(height: 20),
                            _buildStep3Card(),
                          ],
                        );
                      }
                      return IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              width: 340,
                              child: Column(
                                children: [
                                  _buildStep1Card(),
                                  const SizedBox(height: 20),
                                  _buildStep2Card(),
                                ],
                              ),
                            ),
                            const SizedBox(width: 24),
                            Expanded(child: _buildStep3Card(stretchHeight: true)),
                          ],
                        ),
                      );
                    },
                  ),
                  if (_status.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    _buildStatusCard(),
                  ],
                  if (_parsedUsers.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    _buildParsedUsersPreview(),
                  ],
                  if (_createdUsers.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    _buildCreatedUsersSection(),
                  ],
                  if (_errors.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    _buildErrorsSection(),
                  ],
                  const SizedBox(height: 24),
                  _buildPreviewTable(),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: AppColors.background,
      body: content,
    );
  }

  // ═══════════════════════════════════════════════════
  // STEP 1: Download template
  // ═══════════════════════════════════════════════════
  Widget _buildStep1Card() {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: _kitCardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildStepBadge('1'),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Télécharger le modèle',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: Color(0xFF111827),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Utilisez notre structure prédéfinie pour éviter les erreurs de formatage lors de l\'import.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.grey.shade500,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              SizedBox(
                height: 40,
                child: ElevatedButton.icon(
                  onPressed: _downloadTemplate,
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text(
                    'Télécharger .XLSX',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF6D4CF6),
                    foregroundColor: Colors.white,
                    elevation: 2,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    shadowColor: const Color(0xFF6D4CF6).withValues(alpha: 0.3),
                  ),
                ),
              ),
              SizedBox(
                height: 40,
                child: OutlinedButton.icon(
                  onPressed: _downloadCsvTemplate,
                  icon: const Icon(Icons.table_chart_outlined, size: 17),
                  label: const Text(
                    'Télécharger .CSV',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF6D4CF6),
                    side: const BorderSide(color: Color(0xFFD8D0FE)),
                    backgroundColor: const Color(0xFFF5F3FF),
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════
  // STEP 2: Required columns
  // ═══════════════════════════════════════════════════
  Widget _buildStep2Card() {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: _kitCardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildStepBadge('2'),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Colonnes requises',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: Color(0xFF111827),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Colonnes alignées sur la table Utilisateurs (email élève auto-généré si laissé vide) :',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.grey.shade500,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _buildColumnRow('Nom complet *', 'REQUIS', true),
          const SizedBox(height: 8),
          _buildColumnRow('Niveau * (ex: 4P, 9B, 4S)', 'ÉLÈVE', true),
          const SizedBox(height: 8),
          _buildColumnRow('Email', 'AUTO ÉLÈVE', false),
          const SizedBox(height: 8),
          _buildColumnRow('Téléphone / Genre / Date naissance', 'OPTIONNEL', false),
          const SizedBox(height: 8),
          _buildColumnRow('Filière / Classe / Code étudiant', 'OPTIONNEL', false),
          const SizedBox(height: 8),
          _buildColumnRow('Nationalité / Rôle / Adresse', 'OPTIONNEL', false),
        ],
      ),
    );
  }

  Widget _buildColumnRow(String label, String badge, bool isRequired) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: Color(0xFF1E293B),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: isRequired
                  ? const Color(0xFFF5F3FF)
                  : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              badge,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: isRequired
                    ? const Color(0xFF655DD5)
                    : AppColors.textTertiary,
                letterSpacing: 0.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════
  // STEP 3: Upload zone
  // ═══════════════════════════════════════════════════
  Widget _buildStep3Card({bool stretchHeight = false}) {
    final dropzone = MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: _isLoading ? null : _pickFile,
        child: Container(
          width: double.infinity,
          constraints: stretchHeight
              ? const BoxConstraints()
              : const BoxConstraints(minHeight: 240),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
          ),
          child: CustomPaint(
            painter: _DashedBorderPainter(
              color: const Color(0xFFCBD5E1),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 28,
                vertical: 20,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF5F3FF),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0xFF655DD5).withValues(alpha: 0.16),
                      ),
                    ),
                    child: _isLoading
                        ? const Padding(
                            padding: EdgeInsets.all(15),
                            child: IosLoader(color: Color(0xFF6D4CF6)),
                          )
                        : const Icon(
                            Icons.cloud_upload_outlined,
                            size: 28,
                            color: Color(0xFF6D4CF6),
                          ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Glissez-déposez votre fichier ici',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF111827),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Formats acceptés : .xlsx, .xls, .csv jusqu\'à 10 Mo',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: Colors.grey.shade500,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    height: 40,
                    child: OutlinedButton(
                      onPressed: _isLoading ? null : _pickFile,
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF1E293B),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: const Text(
                        'Parcourir les fichiers',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: _kitCardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildStepBadge('3'),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Téléverser le fichier',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: Color(0xFF111827),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Glissez votre fichier complété ci-dessous pour lancer l\'analyse.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.grey.shade500,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (stretchHeight) Expanded(child: dropzone) else dropzone,
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE9EAF2)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.description_outlined,
                  color: Color(0xFF64748B),
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _parsedUsers.isNotEmpty
                            ? '${_parsedUsers.length} utilisateur(s) prêt(s)'
                            : 'Aucun fichier sélectionné',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: _parsedUsers.isNotEmpty
                              ? const Color(0xFF111827)
                              : const Color(0xFF64748B),
                        ),
                      ),
                      if (_parsedUsers.isEmpty)
                        Text(
                          'Veuillez d\'abord choisir un fichier',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Colors.grey.shade500,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  height: 40,
                  child: ElevatedButton(
                    onPressed:
                        (_isImporting || _parsedUsers.isEmpty) ? null : _importUsers,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF6D4CF6),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor:
                          const Color(0xFF6D4CF6).withValues(alpha: 0.4),
                      disabledForegroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: _parsedUsers.isEmpty ? 0 : 2,
                    ),
                    child: Text(
                      _isImporting ? 'Import en cours...' : 'Démarrer l\'importation',
                      style: const TextStyle(
                        fontWeight: FontWeight.w500,
                        fontSize: 13,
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

  // ═══════════════════════════════════════════════════
  // PREVIEW TABLE
  // ═══════════════════════════════════════════════════
  Widget _buildPreviewTable() {
    return Container(
      decoration: _kitCardDecoration(),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Aperçu du format attendu',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: Color(0xFF111827),
                  ),
                ),
                Text(
                  'EXEMPLE DE DONNÉES',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade500,
                    letterSpacing: 1.0,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE9EAF2)),
          SizedBox(
            width: double.infinity,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
                headingRowHeight: 44,
                dataRowMinHeight: 46,
                dataRowMaxHeight: 46,
                columns: const [
                  DataColumn(label: Text('NOM COMPLET *', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B), letterSpacing: 0.6))),
                  DataColumn(label: Text('EMAIL (OPT. ÉLÈVE)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B), letterSpacing: 0.6))),
                  DataColumn(label: Text('TÉLÉPHONE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B), letterSpacing: 0.6))),
                  DataColumn(label: Text('GENRE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B), letterSpacing: 0.6))),
                  DataColumn(label: Text('NIVEAU *', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B), letterSpacing: 0.6))),
                  DataColumn(label: Text('FILIÈRE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B), letterSpacing: 0.6))),
                  DataColumn(label: Text('CLASSE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B), letterSpacing: 0.6))),
                  DataColumn(label: Text('RÔLE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B), letterSpacing: 0.6))),
                ],
                rows: const [
                  DataRow(cells: [
                    DataCell(Text('Ahmed Ben Ali', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Color(0xFF111827)))),
                    DataCell(Text('ahmed.benali@ecole.tn', style: TextStyle(fontSize: 13, color: Color(0xFF64748B)))),
                    DataCell(Text('+216 55 123 456', style: TextStyle(fontSize: 13, color: Color(0xFF64748B)))),
                    DataCell(Text('M', style: TextStyle(fontSize: 13, color: Color(0xFF64748B)))),
                    DataCell(Text('4P', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)))),
                    DataCell(Text('', style: TextStyle(fontSize: 13, color: Color(0xFF64748B)))),
                    DataCell(Text('4ème A', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)))),
                    DataCell(Text('student', style: TextStyle(fontSize: 13, color: Color(0xFF64748B)))),
                  ]),
                  DataRow(cells: [
                    DataCell(Text('Fatma Trabelsi', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Color(0xFF111827)))),
                    DataCell(Text('(auto-généré)', style: TextStyle(fontSize: 12.5, fontStyle: FontStyle.italic, color: Color(0xFF94A3B8)))),
                    DataCell(Text('+216 22 987 654', style: TextStyle(fontSize: 13, color: Color(0xFF64748B)))),
                    DataCell(Text('F', style: TextStyle(fontSize: 13, color: Color(0xFF64748B)))),
                    DataCell(Text('3S', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)))),
                    DataCell(Text('SC', style: TextStyle(fontSize: 13, color: Color(0xFF64748B)))),
                    DataCell(Text('3ème Sc 1', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)))),
                    DataCell(Text('student', style: TextStyle(fontSize: 13, color: Color(0xFF64748B)))),
                  ]),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard() {
    Color bgColor = AppColors.primarySoft;
    Color textColor = AppColors.primary;
    IconData icon = Icons.info;

    if (_status.contains('Erreur') || _status.contains('échec')) {
      bgColor = AppColors.errorSoft;
      textColor = AppColors.error;
      icon = Icons.error;
    } else if (_status.contains('succès') || _status.contains('terminé')) {
      bgColor = AppColors.successSoft;
      textColor = AppColors.success;
      icon = Icons.check_circle;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(icon, color: textColor),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _status,
              style: TextStyle(color: textColor, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildParsedUsersPreview() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_parsedUsers.length} utilisateur(s) trouvé(s)',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Cliquez sur × pour supprimer un utilisateur avant l\'import',
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                ],
              ),
              Row(
                children: [
                  if (_parsedUsers.length > 1)
                    TextButton.icon(
                      onPressed: _isImporting
                          ? null
                          : () {
                              setState(() {
                                _parsedUsers.clear();
                                _status = 'Liste vidée';
                              });
                            },
                      icon: const Icon(Icons.clear_all, size: 18),
                      label: const Text('Tout supprimer'),
                      style: TextButton.styleFrom(foregroundColor: AppColors.error),
                    ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: _isImporting || _parsedUsers.isEmpty
                        ? null
                        : _importUsers,
                    icon: _isImporting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                              child: IosLoader.small(color: AppColors.textOnPrimary),
                          )
                        : const Icon(Icons.upload),
                    label: Text(
                      _isImporting
                          ? 'Import en cours...'
                          : 'Importer maintenant',
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.success,
                      foregroundColor: AppColors.textOnPrimary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            constraints: const BoxConstraints(maxHeight: 300),
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.slate300),
              borderRadius: BorderRadius.circular(8),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _parsedUsers.length,
              separatorBuilder: (_, __) =>
                  Divider(height: 1, color: AppColors.slate200),
              itemBuilder: (context, index) {
                final user = _parsedUsers[index];
                final role = user['role'] ?? 'student';
                final emailVal = user['email']?.trim() ?? '';
                final hasNiveau = user['niveau']?.isNotEmpty == true;
                final hasSection = user['section']?.isNotEmpty == true;
                final hasClass = user['className']?.isNotEmpty == true;
                final hasCode = user['studentCode']?.isNotEmpty == true;
                final metaParts = <String>[
                  if (hasNiveau) 'Niveau: ${user['niveau']}',
                  if (hasSection) 'Filière: ${user['section']}',
                  if (hasClass) 'Classe: ${user['className']}',
                  if (hasCode) 'Code: ${user['studentCode']}',
                ];
                final roleLabel = switch (role) {
                  'student' => 'Élève',
                  'teacher' => 'Enseignant',
                  'admin' => 'Admin',
                  _ => 'Personnel',
                };
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: role == 'student'
                        ? AppColors.warningSoft
                        : AppColors.border,
                    child: Icon(
                      user['gender'] == 'F' ? Icons.female : Icons.male,
                      color: role == 'student'
                          ? AppColors.warning
                          : AppColors.primary,
                    ),
                  ),
                  title: Text(
                    user['fullName'] ?? '',
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        emailVal.isEmpty ? 'Email auto-généré à l\'import' : emailVal,
                        style: TextStyle(
                          fontStyle: emailVal.isEmpty ? FontStyle.italic : FontStyle.normal,
                          color: emailVal.isEmpty ? AppColors.textTertiary : null,
                        ),
                      ),
                      if (metaParts.isNotEmpty)
                        Text(
                          metaParts.join(' • '),
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.success,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                    ],
                  ),
                  isThreeLine: metaParts.isNotEmpty,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: role == 'student'
                              ? AppColors.warningSoft
                              : AppColors.border,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          roleLabel,
                          style: TextStyle(
                            fontSize: 12,
                            color: role == 'student'
                                ? AppColors.warning
                                : AppColors.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        icon: Icon(
                          Icons.close,
                          color: AppColors.error,
                          size: 20,
                        ),
                        tooltip: 'Supprimer de la liste',
                        onPressed: _isImporting
                            ? null
                            : () {
                                setState(() {
                                  _parsedUsers.removeAt(index);
                                  _status =
                                      '${_parsedUsers.length} utilisateur(s) restant(s)';
                                });
                              },
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCreatedUsersSection() {
    return Container(
      margin: const EdgeInsets.only(top: 24),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.success),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle, color: AppColors.success),
              const SizedBox(width: 12),
              Text(
                '$_successCount utilisateur(s) créé(s) avec succès',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AppColors.success,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.warningSoft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(Icons.warning_amber, color: AppColors.warning),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'IMPORTANT: Copiez ou téléchargez les identifiants ci-dessous. Les mots de passe ne seront plus accessibles après fermeture.',
                    style: TextStyle(
                      color: AppColors.warning,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            constraints: const BoxConstraints(maxHeight: 400),
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.slate300),
              borderRadius: BorderRadius.circular(8),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _createdUsers.length,
              separatorBuilder: (_, __) =>
                  Divider(height: 1, color: AppColors.slate200),
              itemBuilder: (context, index) {
                final user = _createdUsers[index];
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: AppColors.successSoft,
                    child: const Icon(Icons.check, color: AppColors.success),
                  ),
                  title: Text(
                    user['fullName'] ?? '',
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  subtitle: Text(user['email'] ?? ''),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.slate100,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: SelectableText(
                          user['password'] ?? '',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 13,
                            color: AppColors.success,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        icon: const Icon(Icons.copy, size: 18),
                        tooltip: 'Copier mot de passe',
                        onPressed: () {
                          Clipboard.setData(
                            ClipboardData(text: user['password'] ?? ''),
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Mot de passe copié!'),
                              duration: Duration(seconds: 1),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          Center(
            child: ElevatedButton.icon(
              onPressed: _exportCredentials,
              icon: const Icon(Icons.download),
              label: const Text('Télécharger tous les identifiants (Excel)'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.textOnPrimary,
                padding: const EdgeInsets.symmetric(
                  horizontal: 32,
                  vertical: 16,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorsSection() {
    return Container(
      margin: const EdgeInsets.only(top: 24),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.error),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error, color: AppColors.error),
              const SizedBox(width: 12),
              Text(
                '$_failCount erreur(s)',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AppColors.error,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            constraints: const BoxConstraints(maxHeight: 200),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: _errors.length,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  '• ${_errors[index]}',
                  style: TextStyle(color: AppColors.error, fontSize: 13),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickFile() async {
    try {
      setState(() {
        _isLoading = true;
        _status = 'Lecture du fichier...';
        _parsedUsers = [];
        _createdUsers = [];
        _errors = [];
      });

      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx', 'xls', 'csv'],
        withData: true,
      );

      if (result != null && result.files.single.bytes != null) {
        final bytes = result.files.single.bytes!;
        final fileName = result.files.single.name.toLowerCase();
        final rows = <List<String>>[];

        if (fileName.endsWith('.csv')) {
          rows.addAll(CsvHelper.parseCsvBytes(bytes));
        } else {
          final excel = Excel.decodeBytes(bytes);
          for (final table in excel.tables.keys) {
            final sheet = excel.tables[table]!;
            for (var i = 0; i < sheet.maxRows; i++) {
              final row = sheet.rows[i];
              if (row.isEmpty) continue;
              final cells = row
                  .map((cell) => cell?.value?.toString().trim() ?? '')
                  .toList();
              if (cells.every((c) => c.isEmpty)) continue;
              rows.add(cells);
            }
            break;
          }
        }

        final warnings = <String>[];
        final users = parseUsersImportRows(rows, warnings: warnings);

        if (!mounted) return;
        setState(() {
          _parsedUsers = users;
          _errors = warnings;
          _status = users.isEmpty
              ? 'Aucun utilisateur valide trouvé dans le fichier'
              : '${users.length} utilisateur(s) prêt(s) à importer';
          _isLoading = false;
        });
      } else {
        if (!mounted) return;
        setState(() {
          _status = 'Aucun fichier sélectionné';
          _isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = UserFriendlyError.format(
          e,
          fallback:
              'Unable to read the selected file. Please verify the file and try again.',
        );
        _isLoading = false;
      });
    }
  }

  String? _resolveSectionCode(String rawSection) {
    final trimmed = rawSection.trim();
    if (trimmed.isEmpty) return null;
    final upper = trimmed.toUpperCase();
    const aliases = {
      'T': 'ST',
      'TECH': 'ST',
      'E': 'EG',
      'ECO': 'EG',
      'I': 'SI',
      'INFO': 'SI',
    };
    final mapped = aliases[upper] ?? upper;
    for (final s in _availableSections) {
      final code = s['code']?.toString() ?? '';
      final name = s['name']?.toString() ?? '';
      if (code.toUpperCase() == upper ||
          code.toUpperCase() == mapped ||
          CsvHelper.normalizeHeader(name) == CsvHelper.normalizeHeader(trimmed)) {
        return code;
      }
    }
    return mapped;
  }

  Map<String, dynamic>? _resolveNiveau(String rawNiveau) {
    final trimmed = rawNiveau.trim();
    if (trimmed.isEmpty) return null;
    final norm = CsvHelper.normalizeHeader(trimmed);
    for (final n in _availableNiveaux) {
      final code = n['code']?.toString() ?? '';
      final name = n['name']?.toString() ?? '';
      if (code.isNotEmpty && CsvHelper.normalizeHeader(code) == norm) {
        return n;
      }
      final shortLabel = formatNiveauCodeShort(code);
      if (shortLabel != null &&
          shortLabel.isNotEmpty &&
          CsvHelper.normalizeHeader(shortLabel) == norm) {
        return n;
      }
      if (name.isNotEmpty && CsvHelper.normalizeHeader(name) == norm) {
        return n;
      }
      if (name.isNotEmpty &&
          CsvHelper.normalizeHeader(formatNiveauFullName(name, code: code)) ==
              norm) {
        return n;
      }
    }
    // Disambiguate "4ème primaire" vs "bac"/"4ème secondaire"
    final inferredCode = () {
      if (norm.contains('primaire')) {
        if (norm.contains('1')) return '1P';
        if (norm.contains('2')) return '2P';
        if (norm.contains('3')) return '3P';
        if (norm.contains('4')) return '4P';
        if (norm.contains('5')) return '5P';
        if (norm.contains('6')) return '6P';
      } else if (norm.contains('bac')) {
        return '4S';
      }
      return null;
    }();
    if (inferredCode != null) {
      for (final n in _availableNiveaux) {
        if ((n['code']?.toString() ?? '').toUpperCase() == inferredCode) {
          return n;
        }
      }
    }
    return null;
  }

  String? _resolveClassId({
    required String rawClassName,
    String? niveauId,
    String? niveauCode,
    String? sectionCode,
    required bool isStudent,
  }) {
    final searchName = rawClassName.toLowerCase().trim();
    if (searchName.isNotEmpty) {
      // Exact match (prefer matching niveauId when provided)
      if (niveauId != null) {
        for (final c in _availableClasses) {
          if ((c['name']?.toString().toLowerCase().trim() ?? '') == searchName &&
              c['niveau_id']?.toString() == niveauId) {
            return c['id']?.toString();
          }
        }
      }
      final exact = _classIdByName[searchName];
      if (exact != null) return exact;

      // Normalized match
      final normalized = searchName.replaceAll(RegExp(r'[\s\-_]'), '');
      for (final entry in _classIdByName.entries) {
        final entryNormalized = entry.key.replaceAll(RegExp(r'[\s\-_]'), '');
        if (entryNormalized == normalized) {
          return entry.value;
        }
      }

      // Contains match
      for (final entry in _classIdByName.entries) {
        if (entry.key.contains(searchName) || searchName.contains(entry.key)) {
          return entry.value;
        }
      }
      return null;
    }

    // Auto-assign student to matching class based on niveau (+ optional section)
    if (isStudent && (niveauId != null || (niveauCode != null && niveauCode.isNotEmpty))) {
      for (final c in _availableClasses) {
        final cNivId = c['niveau_id']?.toString();
        final cNivCode = (c['niveaux'] as Map?)?['code']?.toString();
        final matchesNiveau = (niveauId != null && cNivId == niveauId) ||
            (niveauCode != null &&
                cNivCode?.toLowerCase() == niveauCode.toLowerCase());
        if (!matchesNiveau) continue;

        if (sectionCode != null && sectionCode.isNotEmpty) {
          final cSecCode = (c['sections'] as Map?)?['code']?.toString();
          if (cSecCode != null &&
              cSecCode.toUpperCase() != sectionCode.toUpperCase()) {
            continue;
          }
        }
        return c['id']?.toString();
      }
      if (niveauCode != null) {
        final fallbackIds = _classesByNiveau[niveauCode.toLowerCase()];
        if (fallbackIds != null && fallbackIds.isNotEmpty) {
          return fallbackIds.first;
        }
      }
    }
    return null;
  }

  Future<void> _importUsers() async {
    if (_parsedUsers.isEmpty) return;

    setState(() {
      _isImporting = true;
      _status = 'Préparation de l\'import...';
      _createdUsers = [];
      _errors = [];
      _successCount = 0;
      _failCount = 0;
    });

    await _loadClasses();

    final supabase = Supabase.instance.client;
    final adminClient = SupabaseConfig.adminClient;
    final currentUserId = supabase.auth.currentUser?.id;

    if (currentUserId == null) {
      if (!mounted) return;
      setState(() {
        _status =
            'Your session has expired. Please sign in again to import users.';
        _isImporting = false;
      });
      return;
    }

    final schoolId = await SchoolContext.resolveForWidget(supabase, ref);
    if (schoolId == null || schoolId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _status = 'Impossible de déterminer l\'établissement actuel.';
        _isImporting = false;
      });
      return;
    }

    String? academicYearId;
    try {
      final currentYear = await adminClient
          .from('academic_years')
          .select('id')
          .eq('school_id', schoolId)
          .eq('is_current', true)
          .maybeSingle();
      if (currentYear != null) {
        academicYearId = currentYear['id']?.toString();
      } else {
        final anyYear = await adminClient
            .from('academic_years')
            .select('id')
            .eq('school_id', schoolId)
            .limit(1)
            .maybeSingle();
        academicYearId = anyYear?['id']?.toString();
      }
    } catch (_) {}

    final usedOffsetsByRole = <String, int>{};
    var importedTeachers = false;

    for (var i = 0; i < _parsedUsers.length; i++) {
      final user = _parsedUsers[i];
      if (!mounted) return;
      setState(
        () => _status =
            'Import ${i + 1}/${_parsedUsers.length}: ${user['fullName']}',
      );

      final role = normalizeUsersImportRole(user['role'] ?? 'student');
      final email = (user['email'] ?? '').trim();
      final fullName = (user['fullName'] ?? '').trim();

      try {
        final password = _generatePassword(salt: i + 1);
        final providedCode = (user['studentCode'] ?? '').trim();
        final offset = usedOffsetsByRole[role] ?? 0;
        final code = providedCode.isNotEmpty
            ? providedCode
            : await _generateCode(role, schoolId, offset: offset);
        if (providedCode.isEmpty) {
          usedOffsetsByRole[role] = offset + 1;
        }

        // Resolve niveau, section & class
        String? niveauCode =
            (user['niveau'] ?? '').trim().isNotEmpty ? user['niveau']!.trim() : null;
        String? niveauId;
        final matchedNiveau = _resolveNiveau(niveauCode ?? '');
        if (matchedNiveau != null) {
          niveauId = matchedNiveau['id']?.toString();
          niveauCode = matchedNiveau['code']?.toString() ?? niveauCode;
        }

        final sectionCode = _resolveSectionCode(user['section'] ?? '');
        final rawClassName = (user['className'] ?? '').trim();
        String? classId = _resolveClassId(
          rawClassName: rawClassName,
          niveauId: niveauId,
          niveauCode: niveauCode,
          sectionCode: sectionCode,
          isStudent: role == 'student',
        );

        String assignedClassName = rawClassName;
        if (classId != null) {
          final classInfo = _availableClasses.firstWhere(
            (c) => c['id'] == classId,
            orElse: () => <String, dynamic>{},
          );
          if (classInfo.isNotEmpty) {
            assignedClassName = classInfo['name']?.toString() ?? assignedClassName;
            final classNiveauInfo = classInfo['niveaux'] as Map<String, dynamic>?;
            niveauId ??= classNiveauInfo?['id']?.toString() ??
                classInfo['niveau_id']?.toString();
            niveauCode ??= classNiveauInfo?['code']?.toString();
          }
        }

        // Convert date from DD/MM/YYYY to YYYY-MM-DD for PostgreSQL
        String? formattedDate;
        final rawDate = (user['dateOfBirth'] ?? '').trim();
        if (rawDate.isNotEmpty) {
          final dmy = RegExp(r'^(\d{1,2})[\/\-](\d{1,2})[\/\-](\d{4})$')
              .firstMatch(rawDate);
          if (dmy != null) {
            formattedDate =
                '${dmy.group(3)!}-${dmy.group(2)!.padLeft(2, '0')}-${dmy.group(1)!.padLeft(2, '0')}';
          } else if (RegExp(r'^\d{4}-\d{1,2}-\d{1,2}').hasMatch(rawDate)) {
            formattedDate = rawDate.split('T').first;
          }
        }

        final rawGender = (user['gender'] ?? '').trim().toUpperCase();
        final gender = (rawGender == 'M' || rawGender == 'F') ? rawGender : null;

        final createResult = await UserManagementService.createUser(
          email: email,
          password: password,
          fullName: fullName,
          role: role,
          phone: (user['phone'] ?? '').trim().isNotEmpty
              ? user['phone']!.trim()
              : null,
          studentCode: code,
          classId: role == 'student' ? classId : null,
          academicYearId: role == 'student' ? academicYearId : null,
          dateOfBirth: formattedDate,
          address: (user['address'] ?? '').trim().isNotEmpty
              ? user['address']!.trim()
              : null,
          niveauCode: role == 'student' ? niveauCode : null,
          sectionCode: role == 'student' ? sectionCode : null,
          gender: gender,
          nationality: (user['nationality'] ?? '').trim().isNotEmpty
              ? user['nationality']!.trim()
              : null,
          schoolId: schoolId,
        );

        final createdUser = createResult['user'] as Map?;
        final newUserId = createdUser?['id']?.toString() ?? '';
        final resolvedEmail = createdUser?['email']?.toString() ?? email;

        if (newUserId.isNotEmpty && role == 'student' && niveauId != null) {
          try {
            await adminClient
                .from('users')
                .update({'niveau_id': niveauId})
                .eq('id', newUserId)
                .eq('school_id', schoolId);
          } catch (_) {}
        }

        // Fallback enrollment safety check with school_id if Edge Function didn't insert
        if (newUserId.isNotEmpty &&
            role == 'student' &&
            classId != null &&
            academicYearId != null) {
          try {
            final existingEnroll = await adminClient
                .from('enrollments')
                .select('id')
                .eq('school_id', schoolId)
                .eq('user_id', newUserId)
                .eq('academic_year_id', academicYearId)
                .maybeSingle();
            if (existingEnroll == null) {
              await adminClient.from('enrollments').insert({
                'school_id': schoolId,
                'user_id': newUserId,
                'class_id': classId,
                'academic_year_id': academicYearId,
                'is_active': true,
                'student_code': code,
              });
            }
          } catch (_) {}
        }

        if (role == 'teacher') {
          importedTeachers = true;
        }

        _createdUsers.add({
          'fullName': fullName,
          'email': resolvedEmail,
          'password': password,
          'code': code,
          'className': assignedClassName,
        });
        _successCount++;
      } catch (e) {
        final label = email.isNotEmpty ? email : fullName;
        _errors.add(
          '$label: ${UserFriendlyError.format(e, fallback: 'Unable to import this user.')}',
        );
        _failCount++;
      }
    }

    if (!mounted) return;
    setState(() {
      _isImporting = false;
      _parsedUsers = [];
      _status = 'Import terminé: $_successCount succès, $_failCount échec(s)';
    });
    if (_successCount > 0) {
      ref.invalidate(usersProvider);
      if (importedTeachers) {
        // Refresh any teachers views if applicable
      }
    }
  }

  String _generatePassword({int length = 12, int salt = 0}) {
    const chars =
        'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789!@#\$%&*';
    final random = DateTime.now().microsecondsSinceEpoch + salt * 7919;
    final buffer = StringBuffer();
    for (int i = 0; i < length; i++) {
      buffer.write(
        chars[((random * (i + 1) * 7 + i * 31).abs()) % chars.length],
      );
    }
    return buffer.toString();
  }

  Future<String> _generateCode(
    String role,
    String schoolId, {
    int offset = 0,
  }) async {
    final year = DateTime.now().year;
    final prefix = switch (role) {
      'student' => 'STU',
      'teacher' => 'ENS',
      'admin' => 'ADM',
      _ => 'MGR',
    };
    final countResp = await Supabase.instance.client
        .from('users')
        .select('id')
        .eq('school_id', schoolId)
        .eq('role', role)
        .like('student_code', '$prefix-$year-%');
    final count = (countResp as List).length + 1 + offset;
    return '$prefix-$year-${count.toString().padLeft(4, '0')}';
  }

  List<List<String>> _buildUserTemplateExampleRows() {
    String exampleClass1 = '';
    String exampleNiveau1 = _availableNiveaux.isNotEmpty
        ? (_availableNiveaux.first['code']?.toString() ?? '4P')
        : '4P';
    String exampleNiveau2 = _availableNiveaux.length > 1
        ? (_availableNiveaux[1]['code']?.toString() ?? exampleNiveau1)
        : exampleNiveau1;

    if (_availableClasses.isNotEmpty) {
      exampleClass1 = _availableClasses.first['name']?.toString() ?? '';
      final niveauInfo1 = _availableClasses.first['niveaux'] as Map<String, dynamic>?;
      if (niveauInfo1?['code'] != null) {
        exampleNiveau1 = niveauInfo1!['code'].toString();
      }
      if (_availableClasses.length > 1) {
        final niveauInfo2 =
            _availableClasses[1]['niveaux'] as Map<String, dynamic>?;
        if (niveauInfo2?['code'] != null) {
          exampleNiveau2 = niveauInfo2!['code'].toString();
        }
      }
    }

    return [
      [
        'Ahmed Ben Ali',
        'ahmed.benali@example.com',
        '+216 55 123 456',
        'M',
        '15/03/2015',
        'Tunisienne',
        exampleNiveau1,
        '',
        exampleClass1,
        '',
        'student',
        'Tunis, Tunisie',
      ],
      [
        'Fatma Trabelsi',
        '',
        '+216 22 987 654',
        'F',
        '22/07/2014',
        'Tunisienne',
        exampleNiveau2,
        '',
        '',
        '',
        'student',
        'Sfax, Tunisie',
      ],
    ];
  }

  Future<void> _saveOutputFile({
    required Uint8List bytes,
    required String fileName,
    required String ext,
    required String mimeType,
    required String dialogTitle,
  }) async {
    if (kIsWeb) {
      downloadBytesAsFile(bytes, fileName, mimeType);
    } else {
      await FilePicker.platform.saveFile(
        dialogTitle: dialogTitle,
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: [ext],
        bytes: bytes,
      );
    }
  }

  Future<void> _downloadTemplate() async {
    final excel = Excel.createExcel();
    final sheet = excel['Utilisateurs'];

    for (var col = 0; col < usersImportTemplateHeaders.length; col++) {
      sheet
          .cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: 0))
          .value = TextCellValue(usersImportTemplateHeaders[col]);
    }

    final examples = _buildUserTemplateExampleRows();
    for (var r = 0; r < examples.length; r++) {
      for (var c = 0; c < examples[r].length; c++) {
        sheet
            .cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r + 1))
            .value = TextCellValue(examples[r][c]);
      }
    }

    // Add a school-scoped sheet with available niveaux, filières & classes for reference
    if (_availableClasses.isNotEmpty || _availableNiveaux.isNotEmpty) {
      final refSheet = excel['Niveaux et Classes'];
      refSheet.cell(CellIndex.indexByString('A1')).value = TextCellValue(
        'Code Niveau',
      );
      refSheet.cell(CellIndex.indexByString('B1')).value = TextCellValue(
        'Nom du Niveau',
      );
      refSheet.cell(CellIndex.indexByString('C1')).value = TextCellValue(
        'Nom de la Classe',
      );
      refSheet.cell(CellIndex.indexByString('D1')).value = TextCellValue(
        'Filière',
      );

      var rowIdx = 2;
      if (_availableClasses.isNotEmpty) {
        for (final c in _availableClasses) {
          final niveauInfo = c['niveaux'] as Map<String, dynamic>?;
          final sectionInfo = c['sections'] as Map<String, dynamic>?;
          refSheet.cell(CellIndex.indexByString('A$rowIdx')).value =
              TextCellValue(niveauInfo?['code']?.toString() ?? '');
          refSheet.cell(CellIndex.indexByString('B$rowIdx')).value =
              TextCellValue(
                formatNiveauFullName(
                  niveauInfo?['name']?.toString(),
                  code: niveauInfo?['code']?.toString(),
                ),
              );
          refSheet.cell(CellIndex.indexByString('C$rowIdx')).value =
              TextCellValue(c['name']?.toString() ?? '');
          refSheet.cell(CellIndex.indexByString('D$rowIdx')).value =
              TextCellValue(sectionInfo?['code']?.toString() ?? '');
          rowIdx++;
        }
      } else {
        for (final n in _availableNiveaux) {
          refSheet.cell(CellIndex.indexByString('A$rowIdx')).value =
              TextCellValue(n['code']?.toString() ?? '');
          refSheet.cell(CellIndex.indexByString('B$rowIdx')).value =
              TextCellValue(
                formatNiveauFullName(
                  n['name']?.toString(),
                  code: n['code']?.toString(),
                ),
              );
          rowIdx++;
        }
      }
    }

    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }

    final bytes = excel.encode();
    if (bytes != null) {
      await _saveOutputFile(
        bytes: Uint8List.fromList(bytes),
        fileName: 'modele_import_utilisateurs.xlsx',
        ext: 'xlsx',
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        dialogTitle: 'Enregistrer le modèle XLSX',
      );
    }
  }

  Future<void> _downloadCsvTemplate() async {
    final bytes = CsvHelper.encodeCsvWithBom([
      usersImportTemplateHeaders,
      ..._buildUserTemplateExampleRows(),
    ]);
    await _saveOutputFile(
      bytes: bytes,
      fileName: 'modele_import_utilisateurs.csv',
      ext: 'csv',
      mimeType: 'text/csv;charset=utf-8',
      dialogTitle: 'Enregistrer le modèle CSV',
    );
  }

  Future<void> _exportCredentials() async {
    if (_createdUsers.isEmpty) return;

    final excel = Excel.createExcel();
    final sheet = excel['Identifiants'];

    sheet.cell(CellIndex.indexByString('A1')).value = TextCellValue(
      'Nom complet',
    );
    sheet.cell(CellIndex.indexByString('B1')).value = TextCellValue('Email');
    sheet.cell(CellIndex.indexByString('C1')).value = TextCellValue(
      'Mot de passe',
    );
    sheet.cell(CellIndex.indexByString('D1')).value = TextCellValue('Code');
    sheet.cell(CellIndex.indexByString('E1')).value = TextCellValue('Classe');

    for (var i = 0; i < _createdUsers.length; i++) {
      final row = i + 2;
      sheet.cell(CellIndex.indexByString('A$row')).value = TextCellValue(
        _createdUsers[i]['fullName'] ?? '',
      );
      sheet.cell(CellIndex.indexByString('B$row')).value = TextCellValue(
        _createdUsers[i]['email'] ?? '',
      );
      sheet.cell(CellIndex.indexByString('C$row')).value = TextCellValue(
        _createdUsers[i]['password'] ?? '',
      );
      sheet.cell(CellIndex.indexByString('D$row')).value = TextCellValue(
        _createdUsers[i]['code'] ?? '',
      );
      sheet.cell(CellIndex.indexByString('E$row')).value = TextCellValue(
        _createdUsers[i]['className'] ?? '',
      );
    }

    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }

    final bytes = excel.encode();
    if (bytes != null) {
      final timestamp = DateTime.now()
          .toString()
          .split('.')
          .first
          .replaceAll(':', '-')
          .replaceAll(' ', '_');
      await _saveOutputFile(
        bytes: Uint8List.fromList(bytes),
        fileName: 'identifiants_generes_$timestamp.xlsx',
        ext: 'xlsx',
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        dialogTitle: 'Enregistrer les identifiants',
      );
    }
  }
}

const List<String> usersImportTemplateHeaders = [
  'Nom complet *',
  'Email (optionnel élève)',
  'Téléphone',
  'Genre (M/F)',
  'Date naissance',
  'Nationalité',
  'Niveau *',
  'Filière',
  'Classe',
  'Code étudiant',
  'Rôle',
  'Adresse',
];

const Map<String, List<String>> _usersImportHeaderAliases = {
  'fullName': ['nom complet', 'nom', 'eleve', 'utilisateur', 'full name', 'name'],
  'email': ['email', 'e mail', 'courriel', 'mail'],
  'phone': ['telephone', 'tel', 'phone', 'mobile'],
  'gender': ['genre', 'sexe', 'gender'],
  'dateOfBirth': [
    'date naissance',
    'date de naissance',
    'naissance',
    'dob',
    'date_of_birth',
    'birth date',
  ],
  'nationality': ['nationalite', 'nationality'],
  'niveau': ['niveau', 'level', 'grade', 'niveau_code', 'niveau scolaire'],
  'section': ['filiere', 'section', 'section_code', 'specialite'],
  'className': ['classe', 'class', 'class name'],
  'studentCode': [
    'code etudiant',
    'code eleve',
    'code',
    'student code',
    'student_code',
    'matricule',
  ],
  'role': ['role', 'profil', 'type'],
  'address': ['adresse', 'address'],
};

String normalizeUsersImportRole(String raw) {
  final norm = CsvHelper.normalizeHeader(raw);
  if (norm.isEmpty) return 'student';
  if (norm == 'student' ||
      norm == 'eleve' ||
      norm == 'etudiant' ||
      norm == 'etudiante') {
    return 'student';
  }
  if (norm == 'teacher' ||
      norm == 'professeur' ||
      norm == 'prof' ||
      norm == 'enseignant' ||
      norm == 'enseignante') {
    return 'teacher';
  }
  if (norm == 'admin' ||
      norm == 'administrateur' ||
      norm == 'administratrice') {
    return 'admin';
  }
  if (norm == 'staff' || norm == 'personnel' || norm == 'manager') {
    return 'staff';
  }
  return 'student';
}

/// Header-aware parser for Users CSV/XLSX import rows.
List<Map<String, String>> parseUsersImportRows(
  List<List<String>> rows, {
  List<String>? warnings,
}) {
  if (rows.isEmpty) return const [];
  final hasHeader =
      CsvHelper.looksLikeHeaderRow(rows.first, _usersImportHeaderAliases);
  final headerMap = hasHeader
      ? CsvHelper.buildHeaderIndexMap(rows.first, _usersImportHeaderAliases)
      : null;
  final startIdx = hasHeader ? 1 : 0;

  final users = <Map<String, String>>[];
  for (var i = startIdx; i < rows.length; i++) {
    final cells = rows[i];
    if (cells.every((c) => c.trim().isEmpty)) continue;

    final fullName =
        CsvHelper.readField(cells, headerMap, 'fullName', fallbackIndex: 0);
    if (fullName.isEmpty) continue;

    final email =
        CsvHelper.readField(cells, headerMap, 'email', fallbackIndex: 1);
    final roleRaw =
        CsvHelper.readField(cells, headerMap, 'role', fallbackIndex: 10);
    final role = normalizeUsersImportRole(roleRaw);

    if (role != 'student' && email.isEmpty) {
      warnings?.add(
        'Ligne ${i + 1} ($fullName) ignorée : email requis pour le rôle "$role".',
      );
      continue;
    }

    final rawGender =
        CsvHelper.readField(cells, headerMap, 'gender', fallbackIndex: 3)
            .toUpperCase();
    final gender = switch (rawGender) {
      'M' || 'H' || 'MALE' || 'HOMME' || 'MASCULIN' => 'M',
      'F' || 'FEMALE' || 'FEMME' || 'FEMININ' || 'FÉMININ' => 'F',
      _ => rawGender,
    };

    users.add({
      'fullName': fullName,
      'email': email,
      'phone': CsvHelper.readField(cells, headerMap, 'phone', fallbackIndex: 2),
      'gender': gender,
      'dateOfBirth': CsvHelper.readField(
        cells,
        headerMap,
        'dateOfBirth',
        fallbackIndex: 4,
      ),
      'nationality': CsvHelper.readField(
        cells,
        headerMap,
        'nationality',
        fallbackIndex: 5,
      ),
      'niveau':
          CsvHelper.readField(cells, headerMap, 'niveau', fallbackIndex: 6),
      'section':
          CsvHelper.readField(cells, headerMap, 'section', fallbackIndex: 7),
      'className':
          CsvHelper.readField(cells, headerMap, 'className', fallbackIndex: 8),
      'studentCode': CsvHelper.readField(
        cells,
        headerMap,
        'studentCode',
        fallbackIndex: 9,
      ),
      'role': role,
      'address':
          CsvHelper.readField(cells, headerMap, 'address', fallbackIndex: 11),
    });
  }
  return users;
}

// Custom painter for dashed border on the upload zone
class _DashedBorderPainter extends CustomPainter {
  final Color color;
  _DashedBorderPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    const dashWidth = 8.0;
    const dashSpace = 8.0;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width, size.height),
      const Radius.circular(12),
    );
    final path = Path()..addRRect(rrect);
    final metrics = path.computeMetrics();
    for (final metric in metrics) {
      double distance = 0;
      while (distance < metric.length) {
        final end = (distance + dashWidth).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += dashWidth + dashSpace;
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}