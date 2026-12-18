// ignore_for_file: deprecated_member_use

import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_messages.dart';
import '../../../data/services/school_branding_service.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/admin_sidebar.dart';
import '../../widgets/ios_loader.dart';

/// Fetches bug reports submitted by the currently signed-in admin.
final adminMyBugReportsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final userId = ref.watch(authProvider.select((s) => s.user?.id));
  if (userId == null || userId.isEmpty) return [];

  final supabase = Supabase.instance.client;
  final List<Map<String, dynamic>> combined = [];
  final Set<String> migratedSuggestionIds = {};

  try {
    final resp = await supabase
        .from('bug_reports')
        .select(
          'id, title, description, category, attachment_urls, status, created_at, source_suggestion_id',
        )
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .limit(15);
    for (final row in (resp as List)) {
      final map = Map<String, dynamic>.from(row as Map);
      final srcId = map['source_suggestion_id']?.toString();
      if (srcId != null && srcId.isNotEmpty) {
        migratedSuggestionIds.add(srcId);
      }
      combined.add(map);
    }
  } catch (e) {
    debugPrint('adminMyBugReportsProvider bug_reports note: $e');
  }

  try {
    final suggResp = await supabase
        .from('suggestions')
        .select(
          'id, subject, title, message, body, status, attachment_url, created_at',
        )
        .eq('student_id', userId)
        .or('suggestion_type.eq.bug_report,suggestion_type.eq.bug')
        .order('created_at', ascending: false)
        .limit(15);
    for (final row in (suggResp as List)) {
      final s = Map<String, dynamic>.from(row as Map);
      final sid = s['id']?.toString() ?? '';
      if (sid.isEmpty || migratedSuggestionIds.contains(sid)) continue;
      final singleUrl = s['attachment_url']?.toString().trim() ?? '';
      final rawStatus = (s['status'] ?? 'sent').toString().toLowerCase();
      final mappedStatus = switch (rawStatus) {
        'replied' => 'resolved',
        'read' => 'in_progress',
        'sent' => 'open',
        _ => rawStatus,
      };
      final rawDesc = (s['body']?.toString().trim().isNotEmpty == true)
          ? s['body'].toString()
          : (s['message']?.toString() ?? '');
      combined.add({
        'id': sid,
        'title': (s['title']?.toString().trim().isNotEmpty == true)
            ? s['title'].toString()
            : (s['subject']?.toString() ?? 'Signalement'),
        'description': rawDesc,
        'category': rawDesc.toLowerCase().contains('visuel')
            ? 'visual'
            : rawDesc.toLowerCase().contains('crash')
                ? 'crash'
                : 'functional',
        'attachment_urls':
            singleUrl.isNotEmpty ? <String>[singleUrl] : <String>[],
        'status': mappedStatus,
        'created_at': s['created_at'],
      });
    }
  } catch (e) {
    debugPrint('adminMyBugReportsProvider suggestions note: $e');
  }

  combined.sort((a, b) {
    final da = (a['created_at'] ?? '').toString();
    final db = (b['created_at'] ?? '').toString();
    return db.compareTo(da);
  });
  return combined.take(15).toList();
});

class ReportBugScreen extends ConsumerStatefulWidget {
  const ReportBugScreen({super.key});

  @override
  ConsumerState<ReportBugScreen> createState() => _ReportBugScreenState();
}

class _ReportBugScreenState extends ConsumerState<ReportBugScreen> {
  static const Color _brand = Color(0xFF6D4CF6);

  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descController = TextEditingController();

  String _selectedCategory = 'functional';
  final List<PlatformFile> _attachments = [];
  bool _isSubmitting = false;

  static const _categories = [
    (
      key: 'functional',
      label: 'Bug fonctionnel',
      subtitle: 'Action bloquée, calcul incorrect ou donnée manquante',
      icon: Icons.build_circle_rounded,
      color: Color(0xFF3B82F6),
    ),
    (
      key: 'visual',
      label: 'Bug visuel',
      subtitle: 'Affichage décalé, texte coupé ou problème de mise en page',
      icon: Icons.palette_rounded,
      color: Color(0xFF8B5CF6),
    ),
    (
      key: 'crash',
      label: 'Blocage / Crash',
      subtitle: 'Page figée, erreur critique ou fermeture inattendue',
      icon: Icons.error_outline_rounded,
      color: Color(0xFFEF4444),
    ),
    (
      key: 'other',
      label: 'Autre problème',
      subtitle: 'Lenteur, pièce jointe, export ou autre incident technique',
      icon: Icons.more_horiz_rounded,
      color: Color(0xFF6B7280),
    ),
  ];

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _pickFiles() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withData: true,
        type: FileType.custom,
        allowedExtensions: [
          'png',
          'jpg',
          'jpeg',
          'gif',
          'webp',
          'pdf',
          'txt',
          'log',
          'csv',
          'json',
          'doc',
          'docx',
          'xls',
          'xlsx',
          'zip',
        ],
      );
      if (result == null || result.files.isEmpty) return;

      final validFiles = result.files.where((f) => f.bytes != null).toList();
      if (validFiles.isEmpty) return;

      setState(() {
        for (final f in validFiles) {
          if (_attachments.length >= 6) break;
          final alreadyAdded = _attachments.any(
            (existing) => existing.name == f.name && existing.size == f.size,
          );
          if (!alreadyAdded) {
            _attachments.add(f);
          }
        }
      });
    } catch (e) {
      if (!mounted) return;
      _showSnack(
        UserFriendlyError.format(
          e,
          fallback: 'Impossible de sélectionner les fichiers.',
        ),
        isError: true,
      );
    }
  }

  static bool _isImageExt(String? ext) {
    final e = (ext ?? '').toLowerCase();
    return e == 'png' || e == 'jpg' || e == 'jpeg' || e == 'gif' || e == 'webp';
  }

  static String _mimeTypeForExt(String? ext) {
    switch ((ext ?? '').toLowerCase()) {
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'gif':
        return 'image/gif';
      case 'webp':
        return 'image/webp';
      case 'pdf':
        return 'application/pdf';
      case 'doc':
        return 'application/msword';
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'xls':
        return 'application/vnd.ms-excel';
      case 'xlsx':
        return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      case 'zip':
        return 'application/zip';
      case 'csv':
      case 'log':
      case 'json':
      case 'txt':
        return 'text/plain';
      default:
        return 'application/octet-stream';
    }
  }

  static bool _suggestionsSupportsMime(String mimeType) {
    const allowed = {
      'image/jpeg',
      'image/png',
      'image/gif',
      'image/webp',
      'application/pdf',
      'application/msword',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'text/plain',
    };
    return allowed.contains(mimeType);
  }

  static String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes o';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} Ko';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} Mo';
  }

  Future<String> _uploadAttachment(
    SupabaseClient supabase,
    PlatformFile file,
    int index,
    String? userId,
    String? schoolId,
  ) async {
    final Uint8List? bytes = file.bytes;
    if (bytes == null) {
      throw Exception('Fichier illisible: ${file.name}');
    }
    if (bytes.length > 20 * 1024 * 1024) {
      throw Exception('Le fichier "${file.name}" dépasse 20 Mo.');
    }

    final ext = (file.extension ?? '').toLowerCase();
    final safeName = file.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final ts = DateTime.now().millisecondsSinceEpoch;
    final mimeType = _mimeTypeForExt(ext);
    final storagePath =
        'bug_reports/${schoolId ?? 'global'}/${userId ?? 'admin'}_${ts}_${index}_$safeName';

    if (_suggestionsSupportsMime(mimeType)) {
      try {
        await supabase.storage.from('suggestions').uploadBinary(
              storagePath,
              bytes,
              fileOptions: FileOptions(contentType: mimeType, upsert: true),
            );
        return supabase.storage.from('suggestions').getPublicUrl(storagePath);
      } catch (e) {
        debugPrint('Suggestions bucket upload fallback for ${file.name}: $e');
      }
    }

    // Fallback to unrestricted public documents bucket for logs/xlsx/zip or bucket fallback
    final docPath = 'bug_reports/${schoolId ?? 'global'}/${ts}_${index}_$safeName';
    await supabase.storage.from('documents').uploadBinary(
          docPath,
          bytes,
          fileOptions: FileOptions(contentType: mimeType, upsert: true),
        );
    return supabase.storage.from('documents').getPublicUrl(docPath);
  }

  Future<void> _submitReport() async {
    if (!_formKey.currentState!.validate()) return;
    if (_isSubmitting) return;

    final title = _titleController.text.trim();
    final desc = _descController.text.trim();

    setState(() => _isSubmitting = true);

    try {
      final supabase = Supabase.instance.client;
      final user = ref.read(authProvider).user;
      final branding = ref.read(currentSchoolBrandingProvider).value;
      final schoolName = branding?['name'] as String?;

      final List<String> uploadedUrls = [];
      for (int i = 0; i < _attachments.length; i++) {
        final url = await _uploadAttachment(
          supabase,
          _attachments[i],
          i,
          user?.id,
          user?.schoolId,
        );
        uploadedUrls.add(url);
      }

      final catObj = _categories.firstWhere(
        (c) => c.key == _selectedCategory,
        orElse: () => _categories.first,
      );
      final attachmentNames = _attachments.map((f) => f.name).toList();
      final roleLabel = (user?.role ?? 'admin').toUpperCase();

      bool savedToBugReports = false;
      try {
        await supabase.from('bug_reports').insert({
          'user_id': user?.id,
          'school_id': user?.schoolId,
          'student_name': user?.fullName ?? 'Administrateur',
          'student_code': 'ADMIN • $roleLabel',
          'title': title,
          'description': desc,
          'category': _selectedCategory,
          'attachment_urls': uploadedUrls,
          'status': 'open',
          'device_info': {
            'source': 'admin_dashboard',
            'role': user?.role ?? 'admin',
            'reporter_email': user?.email,
            'reporter_phone': user?.phone,
            'school_name': schoolName,
            'attachment_names': attachmentNames,
          },
          'created_at': DateTime.now().toIso8601String(),
        });
        savedToBugReports = true;
      } catch (e) {
        debugPrint('bug_reports insert note: $e');
      }

      if (!savedToBugReports) {
        final fullDesc = '[BUG REPORT ADMIN - ${catObj.label}]\n$desc';
        final suggPayload = {
          'student_id': user?.id,
          'school_id': user?.schoolId,
          'subject': title,
          'title': title,
          'message': fullDesc,
          'body': fullDesc,
          'suggestion_type': 'bug_report',
          'status': 'sent',
          'has_attachment': uploadedUrls.isNotEmpty,
          if (uploadedUrls.isNotEmpty) 'attachment_url': uploadedUrls.first,
          'student_name': user?.fullName ?? 'Administrateur',
          'student_code': 'ADMIN • $roleLabel',
          'created_at': DateTime.now().toIso8601String(),
        };
        if (uploadedUrls.isEmpty) {
          await supabase.from('suggestions').insert(suggPayload);
        } else {
          final inserted = await supabase
              .from('suggestions')
              .insert(suggPayload)
              .select('id')
              .maybeSingle();
          final suggestionId = inserted?['id']?.toString();
          if (suggestionId != null) {
            for (int i = 0; i < uploadedUrls.length; i++) {
              final file = _attachments.length > i ? _attachments[i] : null;
              try {
                await supabase.from('suggestion_attachments').insert({
                  'suggestion_id': suggestionId,
                  'file_url': uploadedUrls[i],
                  'file_name': file?.name ?? 'fichier_${i + 1}',
                  'file_type': _mimeTypeForExt(file?.extension),
                  'file_size': file?.size ?? 0,
                });
              } catch (_) {}
            }
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _titleController.clear();
        _descController.clear();
        _attachments.clear();
        _selectedCategory = 'functional';
      });
      ref.invalidate(adminMyBugReportsProvider);
      _showSnack(
        'Signalement envoyé avec succès ! L\'équipe Console SaaS l\'a bien reçu.',
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack(
        UserFriendlyError.format(
          e,
          fallback: 'Impossible d\'envoyer le signalement pour le moment.',
        ),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  void _showSnack(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              isError ? Icons.error_outline_rounded : Icons.check_circle_rounded,
              color: Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        backgroundColor: isError ? AppColors.error : const Color(0xFF10B981),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(16),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final myReportsAsync = ref.watch(adminMyBugReportsProvider);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: Row(
        children: [
          const AdminSidebar(currentRoute: '/settings'),
          Expanded(
            child: Column(
              children: [
                _buildTopBar(context),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(32, 24, 32, 40),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 920),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildReportFormCard(),
                            const SizedBox(height: 24),
                            _buildRecentReportsCard(myReportsAsync),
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

  Widget _buildTopBar(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE9EAF2))),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Retour aux paramètres',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () {
              if (Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              } else {
                context.go('/settings');
              }
            },
          ),
          const SizedBox(width: 8),
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.bug_report_rounded,
              color: Color(0xFFEF4444),
              size: 20,
            ),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Signaler un bug',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111827),
                    letterSpacing: -0.3,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Décrivez l\'incident et joignez des captures ou fichiers pour la Console SaaS',
                  style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReportFormCard() {
    return Container(
      padding: const EdgeInsets.all(26),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.025),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Bug Type Selector
            const Text(
              'TYPE DE PROBLÈME',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF64748B),
                letterSpacing: 0.7,
              ),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final twoCols = constraints.maxWidth >= 560;
                final cardWidth = twoCols
                    ? (constraints.maxWidth - 12) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: _categories.map((cat) {
                    final selected = _selectedCategory == cat.key;
                    return SizedBox(
                      width: cardWidth,
                      child: InkWell(
                        onTap: () => setState(() => _selectedCategory = cat.key),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: selected
                                ? cat.color.withOpacity(0.08)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: selected
                                  ? cat.color
                                  : const Color(0xFFE2E8F0),
                              width: selected ? 1.6 : 1.0,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: cat.color.withOpacity(0.14),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(cat.icon, color: cat.color, size: 20),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      cat.label,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: selected
                                            ? cat.color
                                            : const Color(0xFF1E293B),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      cat.subtitle,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (selected)
                                Icon(
                                  Icons.check_circle_rounded,
                                  color: cat.color,
                                  size: 20,
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                );
              },
            ),
            const SizedBox(height: 22),

            // 2. Title
            const Text(
              'TITRE DU SIGNALEMENT',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF64748B),
                letterSpacing: 0.7,
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _titleController,
              decoration: InputDecoration(
                hintText: 'Ex: Erreur lors de l\'enregistrement des notes...',
                hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13.5),
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _brand, width: 1.5),
                ),
              ),
              validator: (v) => (v == null || v.trim().isEmpty)
                  ? 'Veuillez saisir un titre'
                  : null,
            ),
            const SizedBox(height: 20),

            // 3. Description
            const Text(
              'DESCRIPTION DÉTAILLÉE',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF64748B),
                letterSpacing: 0.7,
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _descController,
              maxLines: 6,
              decoration: InputDecoration(
                hintText:
                    'Expliquez comment reproduire le problème, la page concernée et le comportement attendu...',
                hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13.5),
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                contentPadding: const EdgeInsets.all(16),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _brand, width: 1.5),
                ),
              ),
              validator: (v) => (v == null || v.trim().isEmpty)
                  ? 'Veuillez décrire le problème'
                  : null,
            ),
            const SizedBox(height: 22),

            // 4. Attachments
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'PIÈCES JOINTES (CAPTURES D\'ÉCRAN OU FICHIERS)',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF64748B),
                    letterSpacing: 0.7,
                  ),
                ),
                if (_attachments.isNotEmpty)
                  Text(
                    '${_attachments.length}/6 fichier${_attachments.length > 1 ? 's' : ''}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _brand,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            InkWell(
              onTap: _isSubmitting ? null : _pickFiles,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 20),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: const Color(0xFFCBD5E1),
                    width: 1.2,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: _brand.withOpacity(0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.attach_file_rounded,
                        color: _brand,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Ajouter des captures d\'écran ou fichiers',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1E293B),
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'PNG, JPG, PDF, TXT, LOG, CSV, DOCX, XLSX, ZIP (max 6 fichiers, 20 Mo/fichier)',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            if (_attachments.isNotEmpty) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: List.generate(_attachments.length, (index) {
                  final file = _attachments[index];
                  final isImg = _isImageExt(file.extension) && file.bytes != null;
                  return Container(
                    width: isImg ? 112 : 230,
                    padding: isImg
                        ? EdgeInsets.zero
                        : const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: isImg
                        ? Stack(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(11),
                                child: Image.memory(
                                  file.bytes!,
                                  width: 112,
                                  height: 92,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              Positioned(
                                top: 6,
                                right: 6,
                                child: InkWell(
                                  onTap: () => setState(
                                    () => _attachments.removeAt(index),
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withOpacity(0.65),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.close_rounded,
                                      size: 14,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: _brand.withOpacity(0.1),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(
                                  Icons.insert_drive_file_outlined,
                                  size: 18,
                                  color: _brand,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      file.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF1E293B),
                                      ),
                                    ),
                                    Text(
                                      _formatSize(file.size),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                icon: const Icon(
                                  Icons.close_rounded,
                                  size: 16,
                                  color: Color(0xFF64748B),
                                ),
                                onPressed: () => setState(
                                  () => _attachments.removeAt(index),
                                ),
                              ),
                            ],
                          ),
                  );
                }),
              ),
            ],
            const SizedBox(height: 26),

            // 5. Submit Button
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: _isSubmitting ? null : _submitReport,
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: IosLoader(size: 18, color: Colors.white),
                      )
                    : const Icon(Icons.send_rounded, size: 18),
                label: Text(
                  _isSubmitting
                      ? 'Envoi en cours...'
                      : 'Envoyer le signalement à la Console',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _brand,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecentReportsCard(
    AsyncValue<List<Map<String, dynamic>>> reportsAsync,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 14),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Mes signalements envoyés',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Suivez l\'avancement de vos tickets traités par l\'équipe Console SaaS',
                        style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Actualiser',
                  icon: const Icon(Icons.refresh_rounded, size: 19),
                  onPressed: () => ref.invalidate(adminMyBugReportsProvider),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          reportsAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: IosLoader(size: 22)),
            ),
            error: (_, _) => const Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Impossible de charger l\'historique.',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
              ),
            ),
            data: (reports) {
              if (reports.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      'Aucun signalement envoyé pour le moment.',
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                    ),
                  ),
                );
              }
              return Column(
                children: List.generate(reports.length, (i) {
                  final r = reports[i];
                  final status = (r['status'] ?? 'open').toString().toLowerCase();
                  final urls = (r['attachment_urls'] as List?) ?? const [];
                  final createdStr = r['created_at']?.toString();
                  final createdDate = createdStr != null
                      ? DateTime.tryParse(createdStr)?.toLocal()
                      : null;
                  final dateFormatted = createdDate != null
                      ? DateFormat('dd/MM/yyyy • HH:mm').format(createdDate)
                      : '—';
                  final catKey = (r['category'] ?? 'other').toString();
                  final cat = _categories.firstWhere(
                    (c) => c.key == catKey,
                    orElse: () => _categories.last,
                  );

                  return Column(
                    children: [
                      if (i > 0)
                        const Divider(height: 1, color: Color(0xFFF1F5F9)),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: cat.color.withOpacity(0.1),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Icon(cat.icon, color: cat.color, size: 18),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    r['title']?.toString() ?? 'Sans titre',
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF1E293B),
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${cat.label} • $dateFormatted${urls.isNotEmpty ? ' • ${urls.length} pièce(s) jointe(s)' : ''}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            _buildStatusPill(status),
                          ],
                        ),
                      ),
                    ],
                  );
                }),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildStatusPill(String status) {
    final (String label, Color color, Color bg) = switch (status) {
      'in_progress' => (
          'En cours',
          const Color(0xFFD97706),
          const Color(0xFFFEF3C7),
        ),
      'resolved' => (
          'Résolu',
          const Color(0xFF059669),
          const Color(0xFFD1FAE5),
        ),
      'closed' => (
          'Fermé',
          const Color(0xFF475569),
          const Color(0xFFF1F5F9),
        ),
      _ => (
          'En attente',
          const Color(0xFFDC2626),
          const Color(0xFFFEE2E2),
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
