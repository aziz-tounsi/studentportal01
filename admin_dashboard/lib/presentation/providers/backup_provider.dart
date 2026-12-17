import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/config/supabase_config.dart';
import '../../data/services/backup_service.dart';
import 'auth_provider.dart';

class BackupState {
  final bool isLoading;
  final bool isCreatingBackup;
  final bool isRestoring;
  final String? restoringBackupId;
  final List<BackupItem> backups;
  final BackupConfig config;
  final String? errorMessage;
  final String? successMessage;

  BackupState({
    this.isLoading = false,
    this.isCreatingBackup = false,
    this.isRestoring = false,
    this.restoringBackupId,
    this.backups = const [],
    BackupConfig? config,
    this.errorMessage,
    this.successMessage,
  }) : config = config ?? BackupConfig();

  BackupState copyWith({
    bool? isLoading,
    bool? isCreatingBackup,
    bool? isRestoring,
    String? restoringBackupId,
    List<BackupItem>? backups,
    BackupConfig? config,
    String? errorMessage,
    String? successMessage,
    bool clearMessages = false,
    bool clearRestoringId = false,
  }) {
    return BackupState(
      isLoading: isLoading ?? this.isLoading,
      isCreatingBackup: isCreatingBackup ?? this.isCreatingBackup,
      isRestoring: isRestoring ?? this.isRestoring,
      restoringBackupId: clearRestoringId
          ? null
          : (restoringBackupId ?? this.restoringBackupId),
      backups: backups ?? this.backups,
      config: config ?? this.config,
      errorMessage: clearMessages ? null : (errorMessage ?? this.errorMessage),
      successMessage: clearMessages
          ? null
          : (successMessage ?? this.successMessage),
    );
  }
}

final backupProvider = NotifierProvider<BackupNotifier, BackupState>(
  BackupNotifier.new,
);

class BackupNotifier extends Notifier<BackupState> {
  @override
  BackupState build() {
    final tenant = ref.watch(authTenantProvider);
    if (!tenant.isAuthenticated || tenant.schoolId == null) {
      return BackupState(isLoading: false);
    }

    Future.microtask(() => _load());
    return BackupState(isLoading: true);
  }

  Future<String?> _resolveSchoolId() async {
    final authSchoolId = ref.read(authProvider).user?.schoolId;
    if (authSchoolId != null && authSchoolId.isNotEmpty) return authSchoolId;

    final currentUserId = SupabaseConfig.client.auth.currentUser?.id;
    if (currentUserId == null) return null;

    try {
      final userResp = await SupabaseConfig.client
          .from('users')
          .select('school_id')
          .eq('id', currentUserId)
          .maybeSingle();
      return userResp?['school_id'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    final schoolId = await _resolveSchoolId();
    if (schoolId == null) {
      state = state.copyWith(isLoading: false);
      return;
    }

    try {
      final overview = await BackupService.loadOverview(schoolId);
      state = state.copyWith(
        isLoading: false,
        backups: overview.backups,
        config: overview.config,
      );

      // Background check: execute scheduled backup if its due date passed
      Future.microtask(() async {
        try {
          final ran = await BackupService.checkAndRunScheduledBackup(schoolId);
          if (ran) {
            final fresh = await BackupService.loadOverview(schoolId);
            state = state.copyWith(
              backups: fresh.backups,
              config: fresh.config,
            );
          }
        } catch (e) {
          debugPrint('[BackupNotifier] Background schedule check error: $e');
        }
      });
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Impossible de charger les sauvegardes : $e',
      );
    }
  }

  Future<void> refresh() async {
    state = state.copyWith(isLoading: true, clearMessages: true);
    await _load();
  }

  Future<bool> triggerManualBackup() async {
    final schoolId = await _resolveSchoolId();
    if (schoolId == null) {
      state = state.copyWith(errorMessage: 'Établissement introuvable');
      return false;
    }

    state = state.copyWith(isCreatingBackup: true, clearMessages: true);
    try {
      final newItem = await BackupService.createBackup(schoolId);
      final overview = await BackupService.loadOverview(schoolId);

      state = state.copyWith(
        isCreatingBackup: false,
        backups: overview.backups.isNotEmpty
            ? overview.backups
            : [newItem, ...state.backups],
        config: overview.config,
        successMessage:
            'Sauvegarde complète enregistrée sur Supabase (${newItem.formattedSize}).',
      );
      return true;
    } catch (e) {
      state = state.copyWith(
        isCreatingBackup: false,
        errorMessage: 'Échec de la sauvegarde : $e',
      );
      return false;
    }
  }

  Future<bool> restoreBackup(BackupItem item) async {
    final schoolId = await _resolveSchoolId();
    if (schoolId == null) return false;

    state = state.copyWith(
      isRestoring: true,
      restoringBackupId: item.id,
      clearMessages: true,
    );
    try {
      await BackupService.restoreBackup(item.id);
      final overview = await BackupService.loadOverview(schoolId);

      state = state.copyWith(
        isRestoring: false,
        clearRestoringId: true,
        backups: overview.backups,
        config: overview.config,
        successMessage:
            'Restauration terminée (${item.filename}). Un instantané de sécurité pré-restauration a aussi été conservé.',
      );
      return true;
    } catch (e) {
      state = state.copyWith(
        isRestoring: false,
        clearRestoringId: true,
        errorMessage: 'Échec de la restauration : $e',
      );
      return false;
    }
  }

  Future<bool> deleteBackup(BackupItem item) async {
    final schoolId = await _resolveSchoolId();
    if (schoolId == null) return false;

    state = state.copyWith(clearMessages: true);
    try {
      await BackupService.deleteBackup(item);
      state = state.copyWith(
        backups: state.backups.where((b) => b.id != item.id).toList(),
        successMessage: 'Sauvegarde "${item.filename}" supprimée.',
      );
      return true;
    } catch (e) {
      state = state.copyWith(
        errorMessage: 'Impossible de supprimer cette sauvegarde : $e',
      );
      return false;
    }
  }

  Future<void> updateCycle(String newCycle) async {
    final schoolId = await _resolveSchoolId();
    if (schoolId == null) return;

    final optimistic = BackupConfig(
      cycle: newCycle,
      autoEnabled: state.config.autoEnabled,
      lastBackupAt: state.config.lastBackupAt,
      nextBackupAt: state.config.nextBackupAt,
      serverCronActive: state.config.serverCronActive,
    );

    state = state.copyWith(config: optimistic, clearMessages: true);
    try {
      final saved = await BackupService.saveBackupConfig(schoolId, optimistic);
      state = state.copyWith(
        config: saved,
        successMessage:
            'Fréquence mise à jour : ${saved.cycleLabel}.',
      );
    } catch (e) {
      state = state.copyWith(
        errorMessage: 'Impossible d\'enregistrer la fréquence : $e',
      );
    }
  }

  Future<void> toggleAutoBackup(bool enabled) async {
    final schoolId = await _resolveSchoolId();
    if (schoolId == null) return;

    final optimistic = BackupConfig(
      cycle: state.config.cycle,
      autoEnabled: enabled,
      lastBackupAt: state.config.lastBackupAt,
      nextBackupAt: state.config.nextBackupAt,
      serverCronActive: state.config.serverCronActive,
    );

    state = state.copyWith(config: optimistic, clearMessages: true);
    try {
      final saved = await BackupService.saveBackupConfig(schoolId, optimistic);
      state = state.copyWith(config: saved);
    } catch (e) {
      state = state.copyWith(
        errorMessage: 'Impossible de modifier le mode automatique : $e',
      );
    }
  }

  Future<void> download(BackupItem item) async {
    try {
      await BackupService.downloadBackup(item);
    } catch (e) {
      state = state.copyWith(
        errorMessage: 'Impossible de télécharger cette sauvegarde : $e',
      );
    }
  }
}
