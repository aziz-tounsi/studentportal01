import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import '../../core/config/supabase_config.dart';
import '../../core/services/web_export_helper.dart';

class BackupItem {
  final String id;
  final String filename;
  final String schoolId;
  final String triggerType; // 'manual' | 'scheduled' | 'pre_restore'
  final String cycle; // '6h' | '12h' | 'daily' | 'weekly' | 'monthly'
  final DateTime createdAt;
  final DateTime? restoredAt;
  final int sizeBytes;
  final String status; // 'success' | 'failed'
  final String? storagePath;
  final Map<String, int> summary;

  BackupItem({
    required this.id,
    required this.filename,
    required this.schoolId,
    this.triggerType = 'manual',
    this.cycle = 'daily',
    required this.createdAt,
    this.restoredAt,
    required this.sizeBytes,
    this.status = 'success',
    this.storagePath,
    this.summary = const {},
  });

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String get formattedDate {
    return DateFormat('dd/MM/yyyy HH:mm', 'fr_FR').format(createdAt.toLocal());
  }

  String get triggerLabel {
    switch (triggerType) {
      case 'scheduled':
        return 'Auto';
      case 'pre_restore':
        return 'Pré-restauration';
      default:
        return 'Manuelle';
    }
  }

  String get summaryLine {
    if (summary.isEmpty) return '';
    final parts = <String>[];
    final students = summary['students'] ?? 0;
    final teachers = summary['teachers'] ?? 0;
    final classes = summary['classes'] ?? 0;
    final grades = summary['grades'] ?? 0;
    final payments = summary['payments'] ?? 0;
    if (students > 0) parts.add('$students élève(s)');
    if (teachers > 0) parts.add('$teachers prof(s)');
    if (classes > 0) parts.add('$classes classe(s)');
    if (grades > 0) parts.add('$grades note(s)');
    if (payments > 0) parts.add('$payments paiement(s)');
    if (parts.isEmpty) {
      final users = summary['users'] ?? 0;
      return '$users utilisateur(s)';
    }
    return parts.take(4).join(' • ');
  }

  factory BackupItem.fromJson(Map<String, dynamic> json) {
    final rawSummary = json['summary'];
    final parsedSummary = <String, int>{};
    if (rawSummary is Map) {
      for (final entry in rawSummary.entries) {
        final v = entry.value;
        if (v is num) {
          parsedSummary[entry.key.toString()] = v.toInt();
        }
      }
    }

    return BackupItem(
      id: (json['id'] ?? '').toString(),
      filename: (json['filename'] ?? '').toString(),
      schoolId: (json['school_id'] ?? '').toString(),
      triggerType: (json['trigger_type'] ?? 'manual').toString(),
      cycle: (json['cycle'] ?? 'daily').toString(),
      createdAt:
          DateTime.tryParse((json['created_at'] ?? '').toString()) ??
          DateTime.now(),
      restoredAt: json['restored_at'] != null
          ? DateTime.tryParse(json['restored_at'].toString())
          : null,
      sizeBytes: (json['size_bytes'] is num)
          ? (json['size_bytes'] as num).toInt()
          : 0,
      status: (json['status'] ?? 'success').toString(),
      storagePath: json['storage_path']?.toString(),
      summary: parsedSummary,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'filename': filename,
    'school_id': schoolId,
    'trigger_type': triggerType,
    'cycle': cycle,
    'created_at': createdAt.toIso8601String(),
    'restored_at': restoredAt?.toIso8601String(),
    'size_bytes': sizeBytes,
    'status': status,
    'storage_path': storagePath,
    'summary': summary,
  };
}

class BackupConfig {
  final String cycle; // '6h' | '12h' | 'daily' | 'weekly' | 'monthly'
  final bool autoEnabled;
  final DateTime? lastBackupAt;
  final DateTime? nextBackupAt;
  final bool serverCronActive;

  BackupConfig({
    this.cycle = 'daily',
    this.autoEnabled = true,
    this.lastBackupAt,
    this.nextBackupAt,
    this.serverCronActive = false,
  });

  String get cycleLabel {
    switch (cycle) {
      case '6h':
        return 'Toutes les 6 heures';
      case '12h':
        return 'Toutes les 12 heures';
      case 'weekly':
        return 'Hebdomadaire';
      case 'monthly':
        return 'Mensuelle';
      default:
        return 'Quotidienne';
    }
  }

  factory BackupConfig.fromJson(
    Map<String, dynamic> json, {
    bool serverCronActive = false,
  }) => BackupConfig(
    cycle: (json['cycle'] ?? 'daily').toString(),
    autoEnabled: json['auto_enabled'] != false,
    lastBackupAt: json['last_backup_at'] != null
        ? DateTime.tryParse(json['last_backup_at'].toString())
        : null,
    nextBackupAt: json['next_backup_at'] != null
        ? DateTime.tryParse(json['next_backup_at'].toString())
        : null,
    serverCronActive: serverCronActive,
  );

  Map<String, dynamic> toJson() => {
    'cycle': cycle,
    'auto_enabled': autoEnabled,
    'last_backup_at': lastBackupAt?.toIso8601String(),
    'next_backup_at': nextBackupAt?.toIso8601String(),
  };
}

class BackupOverview {
  final List<BackupItem> backups;
  final BackupConfig config;

  BackupOverview({required this.backups, required this.config});
}

class BackupService {
  static const String _bucket = 'school-backups';

  /// Loads backups list and active schedule config from Supabase Postgres (`school_backups` + `school_backup_configs`).
  static Future<BackupOverview> loadOverview(String schoolId) async {
    final client = SupabaseConfig.client;
    try {
      final res = await client.rpc(
        'get_school_backups_overview',
        params: {'p_school_id': schoolId},
      );
      if (res is Map) {
        final cronActive = res['server_cron_active'] == true;
        final cfgJson = res['config'] is Map
            ? Map<String, dynamic>.from(res['config'] as Map)
            : <String, dynamic>{};
        final rawList = (res['backups'] as List?) ?? const [];
        final backups = rawList
            .whereType<Map>()
            .map((e) => BackupItem.fromJson(Map<String, dynamic>.from(e)))
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

        return BackupOverview(
          backups: backups,
          config: BackupConfig.fromJson(
            cfgJson,
            serverCronActive: cronActive,
          ),
        );
      }
    } catch (e) {
      debugPrint('[BackupService] loadOverview RPC error: $e');
    }
    return BackupOverview(backups: const [], config: BackupConfig());
  }

  /// Creates an atomic full snapshot of ALL school tables (admin dashboard & student app) in Supabase Postgres,
  /// and mirrors a clean export JSON into Supabase Storage bucket `school-backups`.
  static Future<BackupItem> createBackup(
    String schoolId, {
    String triggerType = 'manual',
  }) async {
    final client = SupabaseConfig.client;
    final res = await client.rpc(
      'create_school_backup_snapshot',
      params: {
        'p_school_id': schoolId,
        'p_trigger_type': triggerType,
      },
    );

    if (res is! Map || res['success'] != true || res['backup'] is! Map) {
      throw Exception('La création de la sauvegarde a échoué sur Supabase.');
    }

    final item = BackupItem.fromJson(
      Map<String, dynamic>.from(res['backup'] as Map),
    );

    // Best-effort mirror to Storage bucket for external download archive
    Future.microtask(() async {
      try {
        if (item.storagePath != null && item.storagePath!.isNotEmpty) {
          final payload = await client.rpc(
            'get_school_backup_payload',
            params: {'p_backup_id': item.id},
          );
          if (payload != null) {
            final bytes = utf8.encode(
              const JsonEncoder.withIndent('  ').convert(payload),
            );
            await client.storage.from(_bucket).uploadBinary(
              item.storagePath!,
              Uint8List.fromList(bytes),
            );
          }
        }
      } catch (e) {
        debugPrint('[BackupService] Non-fatal storage mirror notice: $e');
      }
    });

    return item;
  }

  /// Updates schedule frequency ('6h' | '12h' | 'daily' | 'weekly' | 'monthly') and autoEnabled in Supabase.
  static Future<BackupConfig> saveBackupConfig(
    String schoolId,
    BackupConfig config,
  ) async {
    final client = SupabaseConfig.client;
    final res = await client.rpc(
      'save_school_backup_config',
      params: {
        'p_school_id': schoolId,
        'p_auto_enabled': config.autoEnabled,
        'p_cycle': config.cycle,
      },
    );
    if (res is Map && res['config'] is Map) {
      return BackupConfig.fromJson(
        Map<String, dynamic>.from(res['config'] as Map),
        serverCronActive: config.serverCronActive,
      );
    }
    return config;
  }

  /// Checks whether a scheduled backup is due for this school and executes it atomically on Supabase.
  static Future<bool> checkAndRunScheduledBackup(String schoolId) async {
    try {
      final res = await SupabaseConfig.client.rpc(
        'run_due_school_backup_for_school',
        params: {'p_school_id': schoolId},
      );
      return res is Map && res['ran'] == true;
    } catch (e) {
      debugPrint('[BackupService] checkAndRunScheduledBackup error: $e');
      return false;
    }
  }

  /// Restores the entire school database state (admin dashboard + student app + auth logins)
  /// from a saved snapshot. Automatically saves a pre_restore safety snapshot beforehand.
  static Future<Map<String, dynamic>> restoreBackup(String backupId) async {
    final res = await SupabaseConfig.client.rpc(
      'restore_school_backup_snapshot',
      params: {'p_backup_id': backupId},
    );
    if (res is Map && res['success'] == true) {
      return Map<String, dynamic>.from(res);
    }
    throw Exception(
      (res is Map ? res['error']?.toString() : null) ??
          'La restauration de la sauvegarde a échoué.',
    );
  }

  /// Deletes a backup snapshot from Postgres and Storage.
  static Future<void> deleteBackup(BackupItem item) async {
    final res = await SupabaseConfig.client.rpc(
      'delete_school_backup',
      params: {'p_backup_id': item.id},
    );
    if (item.storagePath != null && item.storagePath!.isNotEmpty) {
      try {
        await SupabaseConfig.client.storage.from(_bucket).remove([
          item.storagePath!,
        ]);
      } catch (_) {}
    }
    if (res is Map && res['success'] != true) {
      throw Exception(
        res['error']?.toString() ?? 'Suppression de la sauvegarde impossible.',
      );
    }
  }

  /// Downloads backup snapshot JSON locally on Web and Desktop.
  static Future<void> downloadBackup(BackupItem item) async {
    final client = SupabaseConfig.client;
    Uint8List? bytes;

    try {
      final payload = await client.rpc(
        'get_school_backup_payload',
        params: {'p_backup_id': item.id},
      );
      if (payload != null) {
        final jsonStr = const JsonEncoder.withIndent('  ').convert(payload);
        bytes = Uint8List.fromList(utf8.encode(jsonStr));
      }
    } catch (e) {
      debugPrint('[BackupService] RPC payload download warning: $e');
    }

    if (bytes == null &&
        item.storagePath != null &&
        item.storagePath!.isNotEmpty) {
      try {
        bytes = await client.storage.from(_bucket).download(item.storagePath!);
      } catch (e) {
        debugPrint('[BackupService] Storage download warning: $e');
      }
    }

    if (bytes != null) {
      downloadBytesAsFile(bytes, item.filename, 'application/json');
    } else {
      throw Exception('Contenu de la sauvegarde introuvable.');
    }
  }
}
