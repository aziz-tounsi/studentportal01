import 'dart:ui';
import '../../../data/services/user_management_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../data/models/user_model.dart';
import '../../providers/users_provider.dart';
import '../../providers/curriculum_provider.dart';
import '../../providers/classes_provider.dart';
import '../../../core/config/school_context.dart';
import '../../../data/models/class_model.dart';
import '../../../models/curriculum_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_messages.dart';
import '../../widgets/ios_loader.dart';
import '../../widgets/feedback_pill.dart';
import '../teachers/professors_screen.dart' show professorsProvider;

class UserFormDialog extends ConsumerStatefulWidget {
  final UserModel? user;
  const UserFormDialog({super.key, this.user});

  /// Normalizes legacy short section codes (T/E/I) to database section codes (ST/EG/SI).
  static String? normalizeSectionCode(String? code, List<SectionModel> sections) {
    if (code == null || code.isEmpty) return null;
    final upper = code.toUpperCase();
    const aliases = {'T': 'ST', 'E': 'EG', 'I': 'SI'};
    final mapped = aliases[upper] ?? upper;
    for (final s in sections) {
      if (s.code.toUpperCase() == upper || s.code.toUpperCase() == mapped) {
        return s.code;
      }
    }
    return code;
  }

  /// Filters classes strictly to those belonging to the chosen [selectedNiveau] and [selectedSection].
  static List<ClassModel> filterClassesForSelection({
    required List<ClassModel> allClasses,
    required NiveauModel? selectedNiveau,
    required bool requiresFiliere,
    required SectionModel? selectedSection,
  }) {
    if (selectedNiveau == null) return const [];
    if (requiresFiliere && selectedSection == null) return const [];

    return allClasses.where((c) {
      final matchesNiveau =
          (selectedNiveau.id.isNotEmpty && c.gradeLevelId == selectedNiveau.id) ||
          c.gradeLevelName?.toLowerCase() == selectedNiveau.name.toLowerCase() ||
          c.gradeLevelName?.toLowerCase() == selectedNiveau.shortName.toLowerCase();
      if (!matchesNiveau) return false;

      if (!requiresFiliere || selectedSection == null) {
        return c.sectionId == null || (c.sectionName?.isEmpty ?? true);
      }

      return (selectedSection.id.isNotEmpty && c.sectionId == selectedSection.id) ||
          (c.sectionName != null &&
              c.sectionName!.toLowerCase() == selectedSection.name.toLowerCase()) ||
          (c.section != null &&
              c.section!.toLowerCase() == selectedSection.code.toLowerCase());
    }).toList();
  }

  @override
  ConsumerState<UserFormDialog> createState() => _UserFormDialogState();
}

class _UserFormDialogState extends ConsumerState<UserFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _fullNameController;
  late TextEditingController _emailController;
  late TextEditingController _passwordController;
  late TextEditingController _phoneController;
  late TextEditingController _addressController;
  late TextEditingController _nationalityController;
  late TextEditingController _studentCodeController;
  String _selectedRole = 'student';
  String? _selectedNiveauCode;
  String? _selectedSectionCode;
  String? _selectedGender;
  String? _selectedClassId; // For class enrollment
  DateTime? _dateOfBirth;
  bool _isLoading = false;
  bool _showPassword = false;
  String? _generatedCredentials;
  List<Map<String, dynamic>> _schoolSubjects = [];
  final Set<String> _selectedSubjectIds = {};
  bool _subjectsLoading = false;
  String? _resolvedSchoolId;

  bool get isEditing => widget.user != null;


  @override
  void initState() {
    super.initState();
    _fullNameController = TextEditingController(
      text: widget.user?.fullName ?? '',
    );
    _emailController = TextEditingController(text: widget.user?.email ?? '');
    _passwordController = TextEditingController();
    _phoneController = TextEditingController(text: widget.user?.phone ?? '');
    _addressController = TextEditingController(
      text: widget.user?.address ?? '',
    );
    _nationalityController = TextEditingController(
      text: widget.user?.nationality ?? '',
    );
    _studentCodeController = TextEditingController(
      text: widget.user?.studentCode ?? '',
    );
    _selectedRole = widget.user?.role ?? 'student';
    _selectedNiveauCode = widget.user?.niveauCode;
    _selectedSectionCode = widget.user?.sectionCode;
    _selectedGender = widget.user?.gender;
    _dateOfBirth = widget.user?.dateOfBirth;

    _passwordController.addListener(() {
      if (mounted) setState(() {});
    });

    if (!isEditing) {
      _generatePassword();
    } else {
      // Load current enrollment class
      _loadCurrentEnrollment();
      _loadCurrentPassword();
    }
    _loadTeacherSubjects();
  }

  Future<void> _loadTeacherSubjects() async {
    setState(() => _subjectsLoading = true);
    try {
      final supabase = Supabase.instance.client;
      final schoolId = widget.user?.schoolId ??
          await SchoolContext.resolveForWidget(supabase, ref);
      _resolvedSchoolId = schoolId;
      if (schoolId == null || schoolId.isEmpty) {
        if (mounted) setState(() => _subjectsLoading = false);
        return;
      }

      final futures = await Future.wait([
        supabase
            .from('subjects')
            .select('id, name, code')
            .eq('is_active', true)
            .eq('school_id', schoolId)
            .order('name'),
        if (isEditing && widget.user!.role == 'teacher')
          supabase
              .from('teacher_assignments')
              .select('subject_id')
              .eq('teacher_id', widget.user!.id)
              .eq('school_id', schoolId)
              .eq('is_active', true)
        else
          Future.value(<dynamic>[]),
      ]);

      if (!mounted) return;
      final subjects = List<Map<String, dynamic>>.from(futures[0] as List);
      final assignments = futures[1] as List;
      setState(() {
        _schoolSubjects = subjects;
        for (final a in assignments) {
          final sId = a['subject_id']?.toString();
          if (sId != null && sId.isNotEmpty) {
            _selectedSubjectIds.add(sId);
          }
        }
        _subjectsLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _subjectsLoading = false);
    }
  }

  Future<void> _loadCurrentEnrollment() async {
    if (widget.user == null) return;
    try {
      final supabase = Supabase.instance.client;
      final enrollment = await supabase
          .from('enrollments')
          .select('class_id, classes(id, niveau_id, section_id, niveaux:niveaux(code), sections:sections(code))')
          .eq('user_id', widget.user!.id)
          .maybeSingle();
      if (enrollment != null && mounted) {
        final classInfo = enrollment['classes'] as Map<String, dynamic>?;
        final niveauInfo = classInfo?['niveaux'] as Map<String, dynamic>?;
        final sectionInfo = classInfo?['sections'] as Map<String, dynamic>?;
        setState(() {
          _selectedClassId = enrollment['class_id'] as String?;
          _selectedNiveauCode ??= niveauInfo?['code']?.toString();
          _selectedSectionCode ??= sectionInfo?['code']?.toString();
        });
      }
    } catch (e) {
      debugPrint('Error loading enrollment: $e');
    }
  }

  Future<void> _loadCurrentPassword() async {
    if (widget.user == null) return;
    try {
      final supabase = Supabase.instance.client;
      final userData = await supabase
          .from('users')
          .select('initial_password')
          .eq('id', widget.user!.id)
          .maybeSingle();
      if (userData != null && mounted) {
        final pwd = userData['initial_password'] as String?;
        if (pwd != null && pwd.isNotEmpty) {
          _passwordController.text = pwd;
        }
      }
    } catch (e) {
      debugPrint('Error loading password: $e');
    }
  }

  void _generatePassword() {
    const chars =
        'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789!@#\$%&*';
    final random = DateTime.now().millisecondsSinceEpoch;
    final password = List.generate(
      12,
      (i) => chars[(random + i * 17) % chars.length],
    ).join();
    _passwordController.text = password;
  }

  @override
  void dispose() {
    _fullNameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _phoneController.dispose();
    _addressController.dispose();
    _nationalityController.dispose();
    _studentCodeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curriculumState = ref.watch(curriculumProvider);
    final allNiveaux = curriculumState.whenOrNull(data: (s) => s.niveaux) ?? [];

    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
      child: Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      child: Container(
        width: 720,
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
            _buildHeader(),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ── SECTION: IDENTITÉ ──
                      _buildSectionHeader(Icons.badge_outlined, 'Identité'),
                      const SizedBox(height: 20),
                      _buildPremiumTextField(
                        controller: _fullNameController,
                        label: 'Nom complet',
                        placeholder: 'Ex: Jean Dupont',
                        validator: (v) => v == null || v.isEmpty ? 'Requis' : null,
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: _buildPremiumDateField(
                              label: 'Date de naissance',
                              value: _dateOfBirth,
                              onTap: () async {
                                final date = await showDatePicker(
                                  context: context,
                                  initialDate: _dateOfBirth ?? DateTime(2000),
                                  firstDate: DateTime(1950),
                                  lastDate: DateTime.now(),
                                );
                                if (date != null) setState(() => _dateOfBirth = date);
                              },
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildFieldLabel('Genre'),
                                const SizedBox(height: 8),
                                _buildGenderToggle(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 32),

                      // ── SECTION: RÔLE & SCOLARITÉ ──
                      _buildSectionHeader(Icons.school_outlined, 'Rôle & Scolarité'),
                      const SizedBox(height: 16),
                      _buildPremiumDropdown<String>(
                        fieldKey: ValueKey('role_$_selectedRole'),
                        label: 'Rôle',
                        value: _selectedRole,
                        items: const [
                          DropdownMenuItem(value: 'student', child: Text('Élève')),
                          DropdownMenuItem(value: 'teacher', child: Text('Enseignant')),
                          DropdownMenuItem(value: 'staff', child: Text('Personnel')),
                          DropdownMenuItem(value: 'admin', child: Text('Administrateur')),
                        ],
                        onChanged: isEditing
                            ? null
                            : (v) {
                                if (v == null) return;
                                setState(() {
                                  _selectedRole = v;
                                  if (v != 'student') {
                                    _selectedNiveauCode = null;
                                    _selectedSectionCode = null;
                                    _selectedClassId = null;
                                  }
                                });
                              },
                      ),
                      const SizedBox(height: 16),
                      if (_selectedRole == 'teacher') ...[
                        _buildFieldLabel(
                          'Matières enseignées (${_selectedSubjectIds.length} sélectionnée(s))',
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.slate50,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.borderLight),
                          ),
                          child: _subjectsLoading
                              ? const Row(
                                  children: [
                                    IosLoader.small(),
                                    SizedBox(width: 10),
                                    Text(
                                      'Chargement des matières...',
                                      style: TextStyle(fontSize: 13, color: AppColors.textTertiary),
                                    ),
                                  ],
                                )
                              : _schoolSubjects.isEmpty
                                  ? const Text(
                                      'Aucune matière active dans cet établissement',
                                      style: TextStyle(fontSize: 13, color: AppColors.textTertiary),
                                    )
                                  : Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: _schoolSubjects.map((s) {
                                        final sId = s['id']?.toString() ?? '';
                                        final sName = s['name']?.toString() ?? '';
                                        final isSelected = _selectedSubjectIds.contains(sId);
                                        return FilterChip(
                                          label: Text(
                                            sName,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                                              color: isSelected ? const Color(0xFF6D4CF6) : AppColors.slate700,
                                            ),
                                          ),
                                          selected: isSelected,
                                          onSelected: (selected) {
                                            setState(() {
                                              if (selected) {
                                                _selectedSubjectIds.add(sId);
                                              } else {
                                                _selectedSubjectIds.remove(sId);
                                              }
                                            });
                                          },
                                          backgroundColor: Colors.white,
                                          selectedColor: const Color(0xFFF3F0FF),
                                          checkmarkColor: const Color(0xFF6D4CF6),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(8),
                                            side: BorderSide(
                                              color: isSelected
                                                  ? const Color(0xFF6D4CF6)
                                                  : AppColors.borderLight,
                                            ),
                                          ),
                                        );
                                      }).toList(),
                                    ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (_selectedRole == 'student') ...[
                        Consumer(
                          builder: (context, ref, _) {
                            final classesAsync = ref.watch(classesProvider);
                            final allClasses =
                                classesAsync.whenOrNull(data: (s) => s.classes) ?? [];
                            final allSections =
                                curriculumState.whenOrNull(data: (s) => s.sections) ?? [];
                            final sectionOptions = allSections.isNotEmpty
                                ? allSections
                                : sectionsList
                                    .map(
                                      (s) => SectionModel(
                                        id: '',
                                        code: s['code'] as String,
                                        name: s['name'] as String,
                                        shortName: s['short'] as String,
                                        color: s['color'] as String?,
                                      ),
                                    )
                                    .toList();

                            final effectiveNiveauCode = allNiveaux.any(
                              (n) => n.code == _selectedNiveauCode,
                            )
                                ? _selectedNiveauCode
                                : null;
                            final selectedNiveau = allNiveaux
                                .where((n) => n.code == effectiveNiveauCode)
                                .firstOrNull;

                            final classesInNiveau = selectedNiveau == null
                                ? allClasses
                                : allClasses.where((c) {
                                    return (selectedNiveau.id.isNotEmpty &&
                                            c.gradeLevelId == selectedNiveau.id) ||
                                        c.gradeLevelName?.toLowerCase() ==
                                            selectedNiveau.name.toLowerCase() ||
                                        c.gradeLevelName?.toLowerCase() ==
                                            selectedNiveau.shortName.toLowerCase();
                                  }).toList();

                            final bool requiresFiliere = selectedNiveau != null &&
                                (selectedNiveau.hasSections ||
                                    niveauRequiresSection(selectedNiveau.code) ||
                                    classesInNiveau.any((c) => c.sectionId != null));

                            final normalizedSectionCode =
                                UserFormDialog.normalizeSectionCode(
                                  _selectedSectionCode,
                                  sectionOptions,
                                );
                            final effectiveSectionCode = (requiresFiliere &&
                                    sectionOptions.any(
                                      (s) => s.code == normalizedSectionCode,
                                    ))
                                ? normalizedSectionCode
                                : null;
                            final selectedSection = sectionOptions
                                .where((s) => s.code == effectiveSectionCode)
                                .firstOrNull;

                            final canChooseClass = selectedNiveau != null &&
                                (!requiresFiliere || selectedSection != null);

                            final filteredClasses =
                                UserFormDialog.filterClassesForSelection(
                                  allClasses: allClasses,
                                  selectedNiveau: selectedNiveau,
                                  requiresFiliere: requiresFiliere,
                                  selectedSection: selectedSection,
                                );

                            final effectiveClassId = filteredClasses.any(
                              (c) => c.id == _selectedClassId,
                            )
                                ? _selectedClassId
                                : null;

                            String classPlaceholder;
                            if (classesAsync.isLoading && allClasses.isEmpty) {
                              classPlaceholder = 'Chargement des classes...';
                            } else if (selectedNiveau == null) {
                              classPlaceholder = 'Sélectionnez d\'abord un niveau';
                            } else if (requiresFiliere && selectedSection == null) {
                              classPlaceholder = 'Sélectionnez d\'abord une filière';
                            } else if (filteredClasses.isEmpty) {
                              classPlaceholder = requiresFiliere
                                  ? 'Aucune classe pour ce niveau et cette filière'
                                  : 'Aucune classe pour ce niveau';
                            } else {
                              classPlaceholder = 'Sélectionner une classe';
                            }

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildPremiumDropdown<String?>(
                                  fieldKey: ValueKey('niveau_$effectiveNiveauCode'),
                                  label: 'Niveau',
                                  value: effectiveNiveauCode,
                                  items: [
                                    const DropdownMenuItem(
                                      value: null,
                                      child: Text('Sélectionner un niveau'),
                                    ),
                                    ...allNiveaux.map(
                                      (n) => DropdownMenuItem(
                                        value: n.code,
                                        child: Text(n.name),
                                      ),
                                    ),
                                  ],
                                  onChanged: (v) => setState(() {
                                    _selectedNiveauCode = v;
                                    final nextNiveau = allNiveaux
                                        .where((n) => n.code == v)
                                        .firstOrNull;
                                    final nextHasSections = nextNiveau != null &&
                                        (nextNiveau.hasSections ||
                                            niveauRequiresSection(nextNiveau.code));
                                    if (!nextHasSections) {
                                      _selectedSectionCode = null;
                                    }
                                    _selectedClassId = null;
                                  }),
                                ),
                                if (requiresFiliere) ...[
                                  const SizedBox(height: 16),
                                  _buildPremiumDropdown<String?>(
                                    fieldKey: ValueKey(
                                      'filiere_${effectiveNiveauCode}_$effectiveSectionCode',
                                    ),
                                    label: 'Filière',
                                    value: effectiveSectionCode,
                                    items: [
                                      const DropdownMenuItem(
                                        value: null,
                                        child: Text('Sélectionner une filière'),
                                      ),
                                      ...sectionOptions.map(
                                        (s) => DropdownMenuItem(
                                          value: s.code,
                                          child: Text(s.name),
                                        ),
                                      ),
                                    ],
                                    onChanged: (v) => setState(() {
                                      _selectedSectionCode = v;
                                      _selectedClassId = null;
                                    }),
                                  ),
                                ],
                                const SizedBox(height: 16),
                                if (classesAsync.hasError)
                                  Text(
                                    UserFriendlyError.format(
                                      classesAsync.error,
                                      fallback: 'Unable to load classes right now.',
                                    ),
                                    style: const TextStyle(color: AppColors.error, fontSize: 13),
                                  )
                                else
                                  _buildPremiumDropdown<String?>(
                                    fieldKey: ValueKey(
                                      'class_${effectiveNiveauCode}_${effectiveSectionCode}_${filteredClasses.length}_$effectiveClassId',
                                    ),
                                    label: 'Classe',
                                    value: effectiveClassId,
                                    items: [
                                      DropdownMenuItem(
                                        value: null,
                                        child: Text(
                                          classPlaceholder,
                                          style: TextStyle(
                                            color: filteredClasses.isEmpty
                                                ? AppColors.textTertiary
                                                : AppColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                      ...filteredClasses.map(
                                        (c) => DropdownMenuItem(
                                          value: c.id,
                                          child: Text(c.name),
                                        ),
                                      ),
                                    ],
                                    onChanged: (!canChooseClass || filteredClasses.isEmpty)
                                        ? null
                                        : (v) => setState(() => _selectedClassId = v),
                                  ),
                              ],
                            );
                          },
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: _buildNationalityAutocomplete()),
                          const SizedBox(width: 16),
                          Expanded(
                            child: _buildPremiumTextField(
                              controller: _phoneController,
                              label: 'Téléphone',
                              placeholder: 'XX XXX XXX',
                              keyboardType: TextInputType.phone,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 32),

                      // ── SECTION: COMPTE & SÉCURITÉ ──
                      _buildSectionHeader(Icons.lock_outline, 'Compte & Sécurité'),
                      const SizedBox(height: 20),
                      _buildPremiumTextField(
                        controller: _emailController,
                        label: _selectedRole == 'student'
                            ? 'Email (optionnel — auto-généré si vide)'
                            : 'Email professionnel',
                        placeholder: _selectedRole == 'student'
                            ? 'Laisser vide pour email établissement automatique'
                            : 'j.dupont@lycee.fr',
                        enabled: !isEditing,
                        keyboardType: TextInputType.emailAddress,
                        inputFormatters: [
                          FilteringTextInputFormatter.deny(RegExp(r'\s')),
                        ],
                        validator: (v) {
                          final trimmed = v?.trim() ?? '';
                          if (trimmed.isEmpty) {
                            return _selectedRole == 'student' ? null : 'Requis';
                          }
                          final emailRegex = RegExp(r'^[\w\.-]+@([\w-]+\.)+[\w-]{2,4}$');
                          if (!emailRegex.hasMatch(trimmed)) return 'Format email invalide';
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),
                      _buildPasswordSection(),
                      if (_generatedCredentials != null) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: AppColors.successSoft,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.success),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.check_circle, color: AppColors.success),
                                  const SizedBox(width: 8),
                                  Text('Utilisateur créé!', style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.success)),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(_generatedCredentials!, style: const TextStyle(fontFamily: 'monospace')),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            _buildFooter(),
          ],
        ),
      ),
    ),
    );
  }

  // ═══════════════════════════════════════════════════
  // PREMIUM UI COMPONENTS
  // ═══════════════════════════════════════════════════

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        border: Border(bottom: BorderSide(color: AppColors.slate100)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isEditing ? 'Modifier l\'utilisateur' : 'Ajouter un nouvel utilisateur',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 4),
                Text(
                  isEditing ? 'Modifiez les informations du profil.' : 'Créez un profil complet pour le système académique.',
                  style: const TextStyle(fontSize: 13, color: AppColors.textTertiary),
                ),
              ],
            ),
          ),
          InkWell(
            onTap: () => Navigator.pop(context),
            borderRadius: BorderRadius.circular(20),
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.slate50),
              child: const Icon(Icons.close, size: 18, color: AppColors.textTertiary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(IconData icon, String title) {
    return Row(
      children: [
        Container(width: 3, height: 16, decoration: BoxDecoration(color: const Color(0xFF6D4CF6), borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 10),
        Text(
          title.toUpperCase(),
          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.8, color: Color(0xFF4B5563)),
        ),
      ],
    );
  }

  Widget _buildFieldLabel(String label) {
    return Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.slate700));
  }

  Widget _buildPremiumTextField({
    required TextEditingController controller,
    required String label,
    String? placeholder,
    bool enabled = true,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
    String? Function(String?)? validator,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildFieldLabel(label),
        const SizedBox(height: 8),
        TextFormField(
          controller: controller,
          enabled: enabled,
          validator: validator,
          keyboardType: keyboardType,
          inputFormatters: inputFormatters,
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            hintText: placeholder,
            hintStyle: const TextStyle(color: AppColors.textTertiary, fontSize: 14),
            filled: true,
            fillColor: AppColors.slate50,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.borderLight)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.borderLight)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.primary, width: 1.5)),
            disabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.borderLight)),
          ),
        ),
      ],
    );
  }

  Widget _buildPremiumDateField({required String label, required DateTime? value, required VoidCallback onTap}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildFieldLabel(label),
        const SizedBox(height: 8),
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: AppColors.slate50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    value != null ? DateFormat('d MMM yyyy', 'fr_FR').format(value) : 'Sélectionner une date',
                    style: TextStyle(fontSize: 14, color: value != null ? AppColors.textPrimary : AppColors.textTertiary),
                  ),
                ),
                const Icon(Icons.calendar_month, size: 18, color: AppColors.textTertiary),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildGenderToggle() {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: AppColors.slate100, borderRadius: BorderRadius.circular(10)),
      child: Row(children: [_genderPill('M', 'Masculin'), _genderPill('F', 'Féminin')]),
    );
  }

  Widget _genderPill(String value, String label) {
    final isActive = _selectedGender == value;
    return Expanded(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => setState(() => _selectedGender = value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: isActive ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              boxShadow: isActive ? [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 4, offset: const Offset(0, 1))] : null,
            ),
            child: Center(
              child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: isActive ? AppColors.primary : AppColors.textTertiary)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPremiumDropdown<T>({
    Key? fieldKey,
    required String label,
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?>? onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildFieldLabel(label),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: onChanged == null ? AppColors.slate100 : AppColors.slate50,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.borderLight),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButtonFormField<T>(
              key: fieldKey,
              value: value,
              items: items,
              onChanged: onChanged,
              style: const TextStyle(fontSize: 14, color: AppColors.textPrimary),
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 2),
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
      ],
    );
  }

  Widget _buildPasswordSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildFieldLabel(isEditing ? 'Nouveau mot de passe (optionnel)' : 'Mot de passe provisoire'),
        const SizedBox(height: 10),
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
                        controller: _passwordController,
                        obscureText: !_showPassword,
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 14),
                        validator: isEditing ? null : (v) => v == null || v.isEmpty ? 'Requis' : null,
                        decoration: InputDecoration(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          border: InputBorder.none,
                          hintText: isEditing ? 'Laisser vide pour ne pas changer' : 'Mot de passe...',
                          hintStyle: TextStyle(color: AppColors.textTertiary, fontFamily: 'monospace'),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() => _showPassword = !_showPassword),
                      icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility, size: 18, color: AppColors.textTertiary),
                      splashRadius: 18,
                    ),
                    IconButton(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _passwordController.text));
                        FeedbackPill.showInfo(
                          context,
                          'Mot de passe copié',
                          duration: const Duration(seconds: 2),
                        );
                      },
                      icon: const Icon(Icons.copy, size: 18, color: AppColors.textTertiary),
                      splashRadius: 18,
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            InkWell(
              onTap: _generatePassword,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: AppColors.slate100,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.refresh, size: 18, color: AppColors.slate600),
                    SizedBox(width: 6),
                    Text('GÉNÉRER', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.slate600)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  static const List<String> _commonNationalities = [
    'Tunisienne',
    'Algérienne',
    'Marocaine',
    'Française',
    'Libyenne',
    'Égyptienne',
    'Canadienne',
    'Italienne',
    'Espagnole',
    'Allemande',
    'Belge',
    'Suisse',
    'Sénégalaise',
    'Ivoirienne',
    'Camerounaise',
    'Malienne',
    'Mauritanienne',
    'Américaine',
    'Britannique',
    'Turque',
  ];

  Widget _buildNationalityAutocomplete() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildFieldLabel('Nationalité'),
        const SizedBox(height: 8),
        Autocomplete<String>(
          initialValue: TextEditingValue(text: _nationalityController.text),
          optionsBuilder: (TextEditingValue textEditingValue) {
            if (textEditingValue.text.isEmpty) {
              return _commonNationalities;
            }
            return _commonNationalities.where((String option) {
              return option.toLowerCase().contains(textEditingValue.text.toLowerCase());
            });
          },
          onSelected: (String selection) {
            _nationalityController.text = selection;
          },
          fieldViewBuilder: (context, textEditingController, focusNode, onFieldSubmitted) {
            textEditingController.addListener(() {
              if (_nationalityController.text != textEditingController.text) {
                _nationalityController.text = textEditingController.text;
              }
            });
            return TextFormField(
              controller: textEditingController,
              focusNode: focusNode,
              style: const TextStyle(fontSize: 13, color: AppColors.slate800, fontWeight: FontWeight.w500),
              decoration: InputDecoration(
                hintText: 'Tunisienne',
                hintStyle: const TextStyle(fontSize: 13, color: AppColors.textTertiary),
                filled: true,
                fillColor: AppColors.slate50,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.borderLight)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.borderLight)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF6D4CF6), width: 1.5)),
                suffixIcon: const Icon(Icons.arrow_drop_down, color: AppColors.textTertiary),
              ),
            );
          },
          optionsViewBuilder: (context, onSelected, options) {
            return Align(
              alignment: Alignment.topLeft,
              child: Material(
                elevation: 6,
                borderRadius: BorderRadius.circular(10),
                color: Colors.white,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 200, maxWidth: 300),
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    shrinkWrap: true,
                    itemCount: options.length,
                    itemBuilder: (BuildContext context, int index) {
                      final option = options.elementAt(index);
                      return InkWell(
                        onTap: () => onSelected(option),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          child: Text(
                            option,
                            style: const TextStyle(fontSize: 13, color: AppColors.slate800),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildFooter() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
        border: Border(top: BorderSide(color: AppColors.slate100)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          SizedBox(
            height: 40,
            child: TextButton(
              onPressed: () => Navigator.pop(context),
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
              onPressed: _isLoading ? null : _submit,
              icon: _isLoading
                  ? const IosLoader.small(color: Colors.white)
                  : const Icon(Icons.check_rounded, size: 16),
              label: Text(isEditing ? 'Enregistrer' : 'Créer l\'utilisateur', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6D4CF6),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                elevation: 2,
              ),
            ),
          ),
        ],
      ),
    );
  }


  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isLoading = true);
    final notifier = ref.read(usersProvider.notifier);

    bool success;
    final email = _emailController.text;
    final password = _passwordController.text;

    debugPrint('UserFormDialog: Starting submit, isEditing=$isEditing');
    debugPrint('UserFormDialog: fullName=${_fullNameController.text}');
    debugPrint('UserFormDialog: classId=$_selectedClassId');

    if (isEditing) {
      debugPrint('UserFormDialog: Calling updateUser for ${widget.user!.id}');
      success = await notifier.updateUser(
        widget.user!.id,
        fullName: _fullNameController.text,
        phone: _phoneController.text.isNotEmpty ? _phoneController.text : null,
        role: _selectedRole,
        studentCode: _studentCodeController.text.isNotEmpty ? _studentCodeController.text : null,
        dateOfBirth: _dateOfBirth?.toIso8601String().split('T')[0],
        address: _addressController.text.isNotEmpty
            ? _addressController.text
            : null,
        niveauCode: _selectedNiveauCode,
        sectionCode: _selectedSectionCode,
        gender: _selectedGender,
        nationality: _nationalityController.text.isNotEmpty
            ? _nationalityController.text
            : null,
      );
      debugPrint('UserFormDialog: updateUser returned $success');

      // Update password securely via Edge Function if a new one was entered
      if (success && _passwordController.text.isNotEmpty) {
        try {
          await UserManagementService.resetPassword(
            widget.user!.id,
            newPassword: _passwordController.text,
          );
          debugPrint('UserFormDialog: password updated successfully');
        } catch (e) {
          debugPrint('UserFormDialog: password update error: $e');
        }
      }

      // Update enrollment if class is selected
      if (success && _selectedClassId != null && _selectedRole == 'student') {
        debugPrint('UserFormDialog: Calling updateEnrollment');
        final enrollResult = await notifier.updateEnrollment(
          widget.user!.id,
          _selectedClassId!,
        );
        debugPrint('UserFormDialog: updateEnrollment returned $enrollResult');
      }

      // Sync teacher subjects when editing a teacher
      if (success && _selectedRole == 'teacher') {
        try {
          final supabase = Supabase.instance.client;
          final schoolId = _resolvedSchoolId ??
              widget.user?.schoolId ??
              await SchoolContext.resolveForWidget(supabase, ref);
          if (schoolId != null && schoolId.isNotEmpty) {
            final existingResp = await supabase
                .from('teacher_assignments')
                .select('id, subject_id')
                .eq('teacher_id', widget.user!.id)
                .eq('school_id', schoolId)
                .eq('is_active', true);
            final existing = List<Map<String, dynamic>>.from(existingResp as List);
            final existingSubIds = existing
                .map((e) => e['subject_id']?.toString() ?? '')
                .where((id) => id.isNotEmpty)
                .toSet();

            final removedIds = existingSubIds.difference(_selectedSubjectIds);
            for (final sId in removedIds) {
              await supabase
                  .from('teacher_assignments')
                  .update({'is_active': false})
                  .eq('teacher_id', widget.user!.id)
                  .eq('school_id', schoolId)
                  .eq('subject_id', sId);
            }

            final addedIds = _selectedSubjectIds.difference(existingSubIds);
            if (addedIds.isNotEmpty) {
              await supabase.from('teacher_assignments').insert([
                for (final sId in addedIds)
                  {
                    'school_id': schoolId,
                    'teacher_id': widget.user!.id,
                    'subject_id': sId,
                    'is_active': true,
                  },
              ]);
            }
            ref.invalidate(professorsProvider);
          }
        } catch (e) {
          debugPrint('UserFormDialog: error syncing teacher subjects: $e');
        }
      }
    } else {
      success = await notifier.createUser(
        email: email,
        password: password,
        fullName: _fullNameController.text,
        role: _selectedRole,
        phone: _phoneController.text.isNotEmpty ? _phoneController.text : null,
        dateOfBirth: _dateOfBirth?.toIso8601String().split('T')[0],
        address: _addressController.text.isNotEmpty
            ? _addressController.text
            : null,
        niveauCode: _selectedNiveauCode,
        sectionCode: _selectedSectionCode,
        gender: _selectedGender,
        nationality: _nationalityController.text.isNotEmpty
            ? _nationalityController.text
            : null,
        classId: _selectedClassId,
      );

      if (success && _selectedRole == 'teacher' && _selectedSubjectIds.isNotEmpty) {
        try {
          final supabase = Supabase.instance.client;
          final createdUserId = ref.read(usersProvider).value?.lastCreatedUserId;
          final schoolId = _resolvedSchoolId ??
              await SchoolContext.resolveForWidget(supabase, ref);
          if (createdUserId != null &&
              createdUserId.isNotEmpty &&
              schoolId != null &&
              schoolId.isNotEmpty) {
            await supabase.from('teacher_assignments').insert([
              for (final sId in _selectedSubjectIds)
                {
                  'school_id': schoolId,
                  'teacher_id': createdUserId,
                  'subject_id': sId,
                  'is_active': true,
                },
            ]);
          }
          ref.invalidate(professorsProvider);
        } catch (e) {
          debugPrint('UserFormDialog: error saving new teacher subjects: $e');
        }
      }
    }

    setState(() => _isLoading = false);

    if (success && mounted) {
      Navigator.pop(context);

      if (!isEditing) {
        final resolvedEmail =
            ref.read(usersProvider).value?.lastCreatedEmail ?? email;
        // Show credentials dialog for newly created user
        _showCredentialsDialog(
          context,
          _fullNameController.text,
          resolvedEmail,
          password,
        );
      } else {
        FeedbackPill.showSuccess(context, 'Utilisateur modifié avec succès');
      }
    } else if (mounted) {
      final errMsg = ref.read(usersProvider).value?.error;
      Navigator.pop(context);
      FeedbackPill.showError(
        context,
        errMsg != null && errMsg.isNotEmpty
            ? errMsg
            : 'Unable to save user details right now. Please try again.',
      );
    }
  }

  void _showCredentialsDialog(
    BuildContext context,
    String name,
    String email,
    String password,
  ) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.successSoft,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.check_circle,
                color: AppColors.success,
                size: 28,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text('Utilisateur créé !', style: TextStyle(fontSize: 20)),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.warningSoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.warningSoft),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: AppColors.warning,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'IMPORTANT - Sauvegardez ces identifiants',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AppColors.warning,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Communiquez ces informations à l\'utilisateur pour qu\'il puisse se connecter.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.warning,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Nom: $name',
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 16),
            _buildCredentialRow(ctx, 'Email', email),
            const SizedBox(height: 12),
            _buildCredentialRow(ctx, 'Mot de passe', password),
          ],
        ),
        actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        actions: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 46,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Clipboard.setData(
                        ClipboardData(text: 'Email: $email\nMot de passe: $password'),
                      );
                      FeedbackPill.showSuccess(ctx, 'Identifiants copiés !');
                    },
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFFE8EAF0)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.copy_all, size: 16),
                    label: const Text('Copier tout', style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF6B7280))),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 46,
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFFE8EAF0)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Text('Fermer', style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF6B7280))),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCredentialRow(BuildContext context, String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.slate100,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.copy, size: 18),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: value));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('$label copié !'),
                  duration: const Duration(seconds: 1),
                ),
              );
            },
            tooltip: 'Copier',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
        ],
      ),
    );
  }

}
