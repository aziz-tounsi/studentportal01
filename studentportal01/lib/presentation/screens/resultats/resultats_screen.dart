import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../data/models/grade_model.dart';
import '../../../data/repositories/results_repository.dart';
import '../../../data/services/offline_cache_service.dart';
import '../../providers/auth_provider.dart';
import '../../providers/student_context_provider.dart' as ctx;
import '../../widgets/ios_loader.dart';
import '../../widgets/locked_semester_card.dart';

// Results repository provider
final resultsRepositoryProvider = Provider<StudentResultsRepository>((ref) {
  return StudentResultsRepository(Supabase.instance.client);
});

// Current enrollment provider - scoped by authenticated userId & schoolId
final currentEnrollmentProvider = FutureProvider<Map<String, dynamic>?>((ref) async {
  final authSlice = ref.watch(
    authProvider.select(
      (s) => (
        isLoading: s.isLoading,
        isAuthenticated: s.isAuthenticated,
        hasUser: s.user != null,
      ),
    ),
  );
  if (authSlice.isLoading || !authSlice.isAuthenticated || !authSlice.hasUser) {
    return null;
  }
  final repo = ref.watch(resultsRepositoryProvider);
  return repo.getCurrentEnrollment();
});

// Re-export the shared semesters provider for backward compatibility
// This now uses the dynamic provider from student_context_provider
final semestersProvider = FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final semesters = await ref.watch(ctx.semestersProvider.future);
  // Convert SemesterInfo to Map<String, dynamic> for backward compatibility
  return semesters.map<Map<String, dynamic>>((s) => <String, dynamic>{
    'id': s.id,
    'name': s.name,
    'number': s.number,
    'is_current': s.isCurrent,
  }).toList();
});

// Selected semester provider
final resultatsSemesterProvider = StateProvider<int>((ref) => 1);

// Loading state for resultats refresh
final resultatsRefreshingProvider = StateProvider<bool>((ref) => false);

final gradesProvider = FutureProvider.family<List<SubjectGradesSummary>, int>((ref, semesterNumber) async {
  final authSlice = ref.watch(
    authProvider.select(
      (s) => (
        isLoading: s.isLoading,
        isAuthenticated: s.isAuthenticated,
        userId: s.user?.id,
        schoolId: s.user?.schoolId,
        enrollmentId: s.enrollment?.id,
      ),
    ),
  );
  if (authSlice.isLoading || !authSlice.isAuthenticated || authSlice.userId == null) {
    return [];
  }

  try {
    final allSemesters = await ref
        .watch(ctx.semestersProvider.future)
        .timeout(const Duration(seconds: 5));
    if (isSemesterLocked(semesterNumber, allSemesters)) {
      return [];
    }
  } catch (_) {}

  final userId = authSlice.userId!;
  final schoolId = authSlice.schoolId ?? '';
  final preEnrollmentId = authSlice.enrollmentId;

  List<SubjectGradesSummary>? getCachedGrades(String? enrollmentId, String? semesterId) {
    final keys = <String>[
      if (enrollmentId != null && enrollmentId.isNotEmpty && semesterId != null && semesterId.isNotEmpty) ...[
        'cached_grades_v2_${userId}_${schoolId}_${enrollmentId}_$semesterId',
        'cached_grades_${userId}_${schoolId}_${enrollmentId}_$semesterId',
      ],
      if (enrollmentId != null && enrollmentId.isNotEmpty) ...[
        'cached_grades_v2_sem_${userId}_${enrollmentId}_$semesterNumber',
        'cached_grades_sem_${userId}_${enrollmentId}_$semesterNumber',
      ],
    ];
    for (final key in keys) {
      final cached = OfflineCacheService.instance.getListOfMaps(key);
      if (cached != null && cached.isNotEmpty) {
        try {
          return cached.map((m) => SubjectGradesSummary.fromJson(m)).toList();
        } catch (_) {}
      }
    }
    return null;
  }

  if (ConnectivityService.instance.isOffline) {
    final cached = getCachedGrades(preEnrollmentId, null);
    if (cached != null) return cached;
  }

  String? resolvedEnrollmentId = preEnrollmentId;
  String? resolvedSemesterId;

  try {
    final studentCtx = await ref.watch(ctx.studentContextProvider.future).timeout(
      const Duration(seconds: 4),
      onTimeout: () => null,
    );
    final enrollment = await ref.watch(currentEnrollmentProvider.future).timeout(
      const Duration(seconds: 4),
      onTimeout: () => null,
    );
    final semesters = await ref.watch(semestersProvider.future).timeout(
      const Duration(seconds: 4),
      onTimeout: () => <Map<String, dynamic>>[],
    );

    resolvedEnrollmentId = studentCtx?.enrollmentId
        ?? enrollment?['id'] as String?
        ?? authSlice.enrollmentId;
    if (resolvedEnrollmentId == null || resolvedEnrollmentId.isEmpty) {
      return [];
    }

    // Find the semester by number
    final semester = semesters.firstWhere(
      (s) => s['number'] == semesterNumber,
      orElse: () => <String, dynamic>{},
    );

    resolvedSemesterId = semester['id'] as String?;
    if (resolvedSemesterId == null || resolvedSemesterId.isEmpty) {
      return getCachedGrades(resolvedEnrollmentId, null) ?? [];
    }

    final repo = ref.watch(resultsRepositoryProvider);
    final grades = await repo.getStudentGrades(
      enrollmentId: resolvedEnrollmentId,
      semesterId: resolvedSemesterId,
      semesterNumber: semesterNumber,
    );
    if (grades.isNotEmpty) return grades;
  } catch (e) {
    debugPrint('gradesProvider error: $e');
  }

  return getCachedGrades(resolvedEnrollmentId, resolvedSemesterId) ?? [];
});

// ignore: unused_element
List<SubjectGradesSummary> _getDemoGrades(int semesterId) {
  if (semesterId == 1) {
    return [
      SubjectGradesSummary(
        subjectOfferingId: 's1',
        subjectName: 'Mathématiques',
        subjectCode: 'MATH',
        coefficient: 4.0,
        weightsDisplay: 'DC: 25% | DS: 75%',
        components: [
          ComponentGrade(
            componentId: 'c1',
            componentName: 'Devoir de Contrôle 1',
            weightPercent: 12.5,
            grade: 14.5,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c1b',
            componentName: 'Devoir de Contrôle 2',
            weightPercent: 12.5,
            grade: 15.0,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c2',
            componentName: 'Devoir de Synthèse',
            weightPercent: 75,
            grade: 12.0,
            status: 'OK',
          ),
        ],
        average: 12.69,
      ),
      SubjectGradesSummary(
        subjectOfferingId: 's2',
        subjectName: 'Physique',
        subjectCode: 'PHYS',
        coefficient: 4.0,
        weightsDisplay: 'DC: 25% | TP: 25% | DS: 50%',
        components: [
          ComponentGrade(
            componentId: 'c3',
            componentName: 'Devoir de Contrôle',
            weightPercent: 25,
            grade: 15.0,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c4',
            componentName: 'Travaux Pratiques',
            weightPercent: 25,
            grade: 16.5,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c5',
            componentName: 'Devoir de Synthèse',
            weightPercent: 50,
            grade: 11.0,
            status: 'OK',
          ),
        ],
        average: 13.38,
      ),
      SubjectGradesSummary(
        subjectOfferingId: 's3',
        subjectName: 'Sciences de la Vie et de la Terre',
        subjectCode: 'SVT',
        coefficient: 2.0,
        weightsDisplay: 'DC: 25% | DS: 75%',
        components: [
          ComponentGrade(
            componentId: 'c6',
            componentName: 'Devoir de Contrôle',
            weightPercent: 25,
            grade: 13.5,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c7',
            componentName: 'Devoir de Synthèse',
            weightPercent: 75,
            grade: 14.0,
            status: 'OK',
          ),
        ],
        average: 13.88,
      ),
      SubjectGradesSummary(
        subjectOfferingId: 's4',
        subjectName: 'Informatique',
        subjectCode: 'INFO',
        coefficient: 2.0,
        weightsDisplay: 'DC: 25% | TP: 25% | DS: 50%',
        components: [
          ComponentGrade(
            componentId: 'c8',
            componentName: 'Devoir de Contrôle',
            weightPercent: 25,
            grade: 17.0,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c9',
            componentName: 'Travaux Pratiques',
            weightPercent: 25,
            grade: 18.0,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c10',
            componentName: 'Devoir de Synthèse',
            weightPercent: 50,
            grade: 15.5,
            status: 'OK',
          ),
        ],
        average: 16.5,
      ),
      SubjectGradesSummary(
        subjectOfferingId: 's5',
        subjectName: 'Langue Arabe',
        subjectCode: 'AR',
        coefficient: 2.0,
        weightsDisplay: 'DC: 25% | ORAL: 25% | DS: 50%',
        components: [
          ComponentGrade(
            componentId: 'c11',
            componentName: 'Devoir de Contrôle',
            weightPercent: 25,
            grade: 14.0,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c11b',
            componentName: 'Oral',
            weightPercent: 25,
            grade: 15.0,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c12',
            componentName: 'Devoir de Synthèse',
            weightPercent: 50,
            grade: 12.0,
            status: 'OK',
          ),
        ],
        average: 13.25,
      ),
      SubjectGradesSummary(
        subjectOfferingId: 's6',
        subjectName: 'Langue Française',
        subjectCode: 'FR',
        coefficient: 2.0,
        weightsDisplay: 'DC: 25% | ORAL: 25% | DS: 50%',
        components: [
          ComponentGrade(
            componentId: 'c13',
            componentName: 'Devoir de Contrôle',
            weightPercent: 25,
            grade: 11.5,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c13b',
            componentName: 'Oral',
            weightPercent: 25,
            grade: 13.0,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c14',
            componentName: 'Devoir de Synthèse',
            weightPercent: 50,
            grade: 10.5,
            status: 'OK',
          ),
        ],
        average: 11.38,
      ),
      SubjectGradesSummary(
        subjectOfferingId: 's7',
        subjectName: 'Langue Anglaise',
        subjectCode: 'EN',
        coefficient: 2.0,
        weightsDisplay: 'DC: 25% | ORAL: 25% | DS: 50%',
        components: [
          ComponentGrade(
            componentId: 'c15',
            componentName: 'Devoir de Contrôle',
            weightPercent: 25,
            grade: 16.0,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c15b',
            componentName: 'Oral',
            weightPercent: 25,
            grade: 17.0,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c16',
            componentName: 'Devoir de Synthèse',
            weightPercent: 50,
            grade: null,
            status: 'ND',
          ),
        ],
        average: null,
      ),
      SubjectGradesSummary(
        subjectOfferingId: 's8',
        subjectName: 'Philosophie',
        subjectCode: 'PHILO',
        coefficient: 1.0,
        weightsDisplay: 'DC: 33% | DS: 67%',
        components: [
          ComponentGrade(
            componentId: 'c17',
            componentName: 'Devoir de Contrôle',
            weightPercent: 33,
            grade: 12.0,
            status: 'OK',
          ),
          ComponentGrade(
            componentId: 'c18',
            componentName: 'Devoir de Synthèse',
            weightPercent: 67,
            grade: 11.0,
            status: 'OK',
          ),
        ],
        average: 11.33,
      ),
      SubjectGradesSummary(
        subjectOfferingId: 's9',
        subjectName: 'Éducation Physique',
        subjectCode: 'EPS',
        coefficient: 1.0,
        weightsDisplay: 'Évaluation: 100%',
        components: [
          ComponentGrade(
            componentId: 'c19',
            componentName: 'Évaluation Pratique',
            weightPercent: 100,
            grade: 15.0,
            status: 'OK',
          ),
        ],
        average: 15.0,
      ),
    ];
  }

  // Semester 2 - partial data
  return [
    SubjectGradesSummary(
      subjectOfferingId: 's21',
      subjectName: 'Mathématiques',
      subjectCode: 'MATH',
      coefficient: 4.0,
      weightsDisplay: 'DC: 25% | DS: 75%',
      components: [
        ComponentGrade(
          componentId: 'c21',
          componentName: 'Devoir de Contrôle 1',
          weightPercent: 12.5,
          grade: null,
          status: 'ND',
        ),
        ComponentGrade(
          componentId: 'c21b',
          componentName: 'Devoir de Contrôle 2',
          weightPercent: 12.5,
          grade: null,
          status: 'ND',
        ),
        ComponentGrade(
          componentId: 'c22',
          componentName: 'Devoir de Synthèse',
          weightPercent: 75,
          grade: null,
          status: 'ND',
        ),
      ],
      average: null,
    ),
    SubjectGradesSummary(
      subjectOfferingId: 's22',
      subjectName: 'Physique',
      subjectCode: 'PHYS',
      coefficient: 4.0,
      weightsDisplay: 'DC: 25% | TP: 25% | DS: 50%',
      components: [
        ComponentGrade(
          componentId: 'c23',
          componentName: 'Devoir de Contrôle',
          weightPercent: 25,
          grade: null,
          status: 'ND',
        ),
        ComponentGrade(
          componentId: 'c24',
          componentName: 'Travaux Pratiques',
          weightPercent: 25,
          grade: null,
          status: 'ND',
        ),
        ComponentGrade(
          componentId: 'c25',
          componentName: 'Devoir de Synthèse',
          weightPercent: 50,
          grade: null,
          status: 'ND',
        ),
      ],
      average: null,
    ),
  ];
}

class ResultatsScreen extends ConsumerWidget {
  const ResultatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final selectedSemester = ref.watch(resultatsSemesterProvider);
    final gradesAsync = ref.watch(gradesProvider(selectedSemester));

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(l10n.resultats),
        backgroundColor: AppColors.tileResultats,
        foregroundColor: Colors.white,
      ),
      body: Column(
        children: [
          // Semester selector
          Container(
            margin: const EdgeInsets.all(AppSizes.paddingM),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppSizes.radiusL),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _SemesterTab(
                    label: '${l10n.semester} 1',
                    isSelected: selectedSemester == 1,
                    onTap: () => ref.read(resultatsSemesterProvider.notifier).state = 1,
                  ),
                ),
                Expanded(
                  child: _SemesterTab(
                    label: '${l10n.semester} 2',
                    isSelected: selectedSemester == 2,
                    onTap: () => ref.read(resultatsSemesterProvider.notifier).state = 2,
                  ),
                ),
              ],
            ),
          ),
          // Content
          Expanded(
            child: gradesAsync.when(
              skipLoadingOnReload: true,
              skipLoadingOnRefresh: true,
              data: (grades) {
                if (grades.isEmpty) {
                  return Align(
                    alignment: const Alignment(0, -0.45),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: Colors.white,
                            width: 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.05),
                              blurRadius: 20,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: const LinearGradient(
                                  colors: [Color(0xFF06B6D4), Color(0xFF2563EB)],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFF2563EB).withValues(alpha: 0.35),
                                    blurRadius: 18,
                                    offset: const Offset(0, 8),
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.bar_chart_rounded,
                                size: 36,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 20),
                            Text(
                              'Aucun résultat disponible',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF1F2937),
                                letterSpacing: -0.4,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Les notes pour le Trimestre $selectedSemester n\'ont pas encore été publiées par l\'établissement.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: Color(0xFF6B7280),
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                // Calculate semester average
                double totalWeighted = 0;
                double totalCoeff = 0;
                for (final g in grades) {
                  if (g.average != null) {
                    totalWeighted += g.average! * g.coefficient;
                    totalCoeff += g.coefficient;
                  }
                }
                final semesterAverage = totalCoeff > 0 ? totalWeighted / totalCoeff : null;

                return ListView(
                  padding: const EdgeInsets.symmetric(horizontal: AppSizes.paddingM),
                  children: [
                    // Semester average card
                    if (semesterAverage != null) ...[
                      _SemesterAverageCard(
                        average: semesterAverage,
                        semester: selectedSemester,
                      ),
                      const SizedBox(height: AppSizes.paddingL),
                    ],
                    // Subject grades
                    ...grades.map((subject) => _SubjectGradeCard(subject: subject)),
                    const SizedBox(height: 140),
                  ],
                );
              },
              loading: () => const Center(child: IosLoader()),
              error: (error, stack) => Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.error_outline, size: 48, color: AppColors.error),
                    const SizedBox(height: AppSizes.paddingM),
                    Text(l10n.error),
                    TextButton(
                      onPressed: () => ref.refresh(gradesProvider(selectedSemester)),
                      child: Text(l10n.retry),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SemesterTab extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _SemesterTab({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: AppSizes.paddingM),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.tileResultats : Colors.transparent,
          borderRadius: BorderRadius.circular(AppSizes.radiusL - 4),
        ),
        child: Center(
          child: Text(
            label,
            style: Localizations.localeOf(context).languageCode == 'ar'
                ? GoogleFonts.cairo(
                    color: isSelected ? Colors.white : AppColors.textSecondary,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                    fontSize: 13,
                  )
                : TextStyle(
                    color: isSelected ? Colors.white : AppColors.textSecondary,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  ),
          ),
        ),
      ),
    );
  }
}

class _SemesterAverageCard extends StatelessWidget {
  final double average;
  final int semester;

  const _SemesterAverageCard({
    required this.average,
    required this.semester,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isPassing = average >= 10;

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSizes.cardBorderRadius),
      ),
      child: Container(
        padding: const EdgeInsets.all(AppSizes.paddingL),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              isPassing ? const Color(0xFF06B6D4) : AppColors.error,
              isPassing ? const Color(0xFF2563EB) : AppColors.error.withValues(alpha: 0.8),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(AppSizes.cardBorderRadius),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${l10n.semesterAverage} $semester',
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: AppSizes.paddingS),
            Text(
              average.toStringAsFixed(2),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 40,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: AppSizes.paddingS),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSizes.paddingM,
                  vertical: AppSizes.paddingS,
                ),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(AppSizes.radiusL),
                ),
                child: Text(
                  isPassing ? l10n.passed : l10n.failed,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SubjectGradeCard extends StatefulWidget {
  final SubjectGradesSummary subject;

  const _SubjectGradeCard({required this.subject});

  @override
  State<_SubjectGradeCard> createState() => _SubjectGradeCardState();
}

class _SubjectGradeCardState extends State<_SubjectGradeCard> {
  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final hasAverage = widget.subject.average != null;
    final isPassing = hasAverage && widget.subject.average! >= 10;
    final averageColor = !hasAverage 
        ? AppColors.textLight 
        : (isPassing ? AppColors.success : AppColors.error);

    return Card(
      margin: const EdgeInsets.only(bottom: AppSizes.paddingM),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSizes.cardBorderRadius),
      ),
      child: Column(
        children: [
          // Header (always visible)
          InkWell(
            onTap: () => setState(() => _isExpanded = !_isExpanded),
            borderRadius: BorderRadius.circular(AppSizes.cardBorderRadius),
            child: Padding(
              padding: const EdgeInsets.all(AppSizes.paddingM),
              child: Row(
                children: [
                  // Average circle
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: averageColor.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                      border: Border.all(color: averageColor, width: 2),
                    ),
                    child: Center(
                      child: Text(
                        hasAverage 
                            ? widget.subject.average!.toStringAsFixed(1)
                            : 'ND',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: averageColor,
                          fontSize: hasAverage ? 16 : 14,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSizes.paddingM),
                  // Subject info
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.subject.subjectName,
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                        if (widget.subject.subjectCode != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            widget.subject.subjectCode!,
                            style: TextStyle(
                              color: AppColors.textLight,
                              fontSize: 12,
                            ),
                          ),
                        ],
                        const SizedBox(height: 4),
                        Text(
                          '${l10n.coefficient}: ${widget.subject.coefficient.toStringAsFixed(1)}',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Expand icon
                  Icon(
                    _isExpanded ? Icons.expand_less : Icons.expand_more,
                    color: AppColors.textLight,
                  ),
                ],
              ),
            ),
          ),
          // Expanded content
          if (_isExpanded) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(AppSizes.paddingM),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Weights display
                  Container(
                    padding: const EdgeInsets.all(AppSizes.paddingS),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(AppSizes.radiusS),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.pie_chart, size: 16, color: AppColors.textLight),
                        const SizedBox(width: AppSizes.paddingS),
                        Text(
                          widget.subject.weightsDisplay,
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSizes.paddingM),
                  // Components table
                  ...widget.subject.components.map((component) {
                    final isGraded = component.status == 'OK' && component.grade != null;
                    final gradeColor = !isGraded 
                        ? AppColors.textLight
                        : (component.grade! >= 10 ? AppColors.success : AppColors.error);

                    return Padding(
                      padding: const EdgeInsets.only(bottom: AppSizes.paddingS),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: Text(
                              component.localizedComponentName(
                                l10n.locale.languageCode,
                                fallback: l10n.formatGradeComponentName(
                                  component.componentName,
                                ),
                              ),
                              style: const TextStyle(fontSize: 14),
                            ),
                          ),
                          Expanded(
                            flex: 1,
                            child: Text(
                              '${component.weightPercent.toStringAsFixed(0)}%',
                              style: TextStyle(
                                color: AppColors.textLight,
                                fontSize: 12,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          Expanded(
                            flex: 1,
                            child: Text(
                              component.displayGrade,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: gradeColor,
                                fontSize: 14,
                              ),
                              textAlign: TextAlign.right,
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
