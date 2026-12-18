import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/school_context.dart';
import '../../core/config/supabase_config.dart';
import '../../core/utils/csv_helper.dart';
import '../../core/utils/error_messages.dart';
import '../../core/utils/niveau_helper.dart';
import '../../core/utils/school_niveaux_scope.dart';
import '../../data/services/user_management_service.dart';
import '../../repositories/results_repository.dart';
import 'admin_bulk_import_view.dart';

// ═══════════════════════════════════════════════════════════════════════════
// SHARED HELPERS FOR ENTITY BULK IMPORTS
// ═══════════════════════════════════════════════════════════════════════════

class _BulkTenantHelper {
  static String normalize(String input) {
    var s = input.trim().toLowerCase();
    const accents = {
      'à': 'a',
      'â': 'a',
      'ä': 'a',
      'é': 'e',
      'è': 'e',
      'ê': 'e',
      'ë': 'e',
      'î': 'i',
      'ï': 'i',
      'ô': 'o',
      'ö': 'o',
      'ù': 'u',
      'û': 'u',
      'ü': 'u',
      'ç': 'c',
    };
    accents.forEach((k, v) {
      s = s.replaceAll(k, v);
    });
    return s.replaceAll(RegExp(r'\s+'), ' ');
  }

  static bool isHeaderValue(String cell0, List<String> headerKeywords) {
    final norm = normalize(cell0).replaceAll('*', '').trim();
    return headerKeywords.any((kw) => norm == normalize(kw));
  }

  static Future<String?> resolveSchoolId() async {
    final client = Supabase.instance.client;
    final fromContext = await SchoolContext.resolveSchoolIdNullable(client);
    if (fromContext != null && fromContext.isNotEmpty) {
      return fromContext;
    }
    final uid = client.auth.currentUser?.id;
    if (uid == null) return null;
    final profile = await client
        .from('users')
        .select('school_id')
        .eq('id', uid)
        .maybeSingle();
    return profile?['school_id']?.toString();
  }

  static String? parseIsoDate(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    // YYYY-MM-DD or ISO timestamp
    final isoMatch = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(trimmed);
    if (isoMatch != null) {
      final y = isoMatch.group(1)!;
      final m = isoMatch.group(2)!.padLeft(2, '0');
      final d = isoMatch.group(3)!.padLeft(2, '0');
      return '$y-$m-$d';
    }

    // DD/MM/YYYY or DD-MM-YYYY
    final dmyMatch =
        RegExp(r'^(\d{1,2})[\/\-](\d{1,2})[\/\-](\d{4})$').firstMatch(trimmed);
    if (dmyMatch != null) {
      final d = dmyMatch.group(1)!.padLeft(2, '0');
      final m = dmyMatch.group(2)!.padLeft(2, '0');
      final y = dmyMatch.group(3)!;
      return '$y-$m-$d';
    }

    final parsed = DateTime.tryParse(trimmed);
    if (parsed != null) {
      return '${parsed.year.toString().padLeft(4, '0')}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
    }
    return null;
  }

  static String generatePassword({int length = 12, int seedSalt = 0}) {
    const chars =
        'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789!@#\$%&*';
    final random = DateTime.now().microsecondsSinceEpoch + seedSalt * 7919;
    final buffer = StringBuffer();
    for (var i = 0; i < length; i++) {
      buffer.write(chars[((random * (i + 1) * 7 + i * 31).abs()) % chars.length]);
    }
    return buffer.toString();
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 1. TEACHERS (PROFESSEURS) BULK IMPORT
// ═══════════════════════════════════════════════════════════════════════════

class TeachersBulkImportView extends StatelessWidget {
  final VoidCallback onBack;

  const TeachersBulkImportView({
    super.key,
    required this.onBack,
  });

  static const List<String> templateHeaders = [
    'Nom complet *',
    'Email *',
    'Téléphone',
    'Matières',
    'Niveaux',
    'Classes',
    'App Élève',
    'Genre',
  ];

  static const Map<String, List<String>> _headerAliases = {
    'fullName': ['nom complet', 'nom', 'professeur', 'full name', 'name'],
    'email': ['email', 'e-mail', 'courriel', 'mail'],
    'phone': ['telephone', 'tel', 'phone', 'mobile'],
    'subjects': ['matieres', 'matiere', 'specialites', 'specialite', 'subjects', 'subject'],
    'niveaux': ['niveaux', 'niveau', 'levels', 'level', 'grade levels'],
    'classes': ['classes', 'classe', 'class'],
    'visibleInStudentApp': [
      'app eleve',
      'application eleve',
      'visible app eleve',
      'visible',
      'visibilite',
      'visible_in_student_app',
    ],
    'gender': ['genre', 'sexe', 'gender'],
  };

  static bool parseVisibleFlag(String raw) {
    final norm = _BulkTenantHelper.normalize(raw);
    if (norm.isEmpty) return true;
    const falseValues = {'non', 'no', 'false', '0', 'masque', 'masquee', 'cache', 'off'};
    return !falseValues.contains(norm);
  }

  /// Header-aware parser for teacher CSV/XLSX tables (also supports legacy 5-column layout).
  static List<Map<String, String>> parseTeacherRows(List<List<String>> rows) {
    if (rows.isEmpty) return const [];
    final hasHeader = CsvHelper.looksLikeHeaderRow(rows.first, _headerAliases);
    final headerMap =
        hasHeader ? CsvHelper.buildHeaderIndexMap(rows.first, _headerAliases) : null;
    final startIdx = hasHeader ? 1 : 0;

    final result = <Map<String, String>>[];
    for (var i = startIdx; i < rows.length; i++) {
      final cells = rows[i];
      if (cells.every((c) => c.trim().isEmpty)) continue;

      final fullName = CsvHelper.readField(cells, headerMap, 'fullName', fallbackIndex: 0);
      final email = CsvHelper.readField(cells, headerMap, 'email', fallbackIndex: 1);
      if (fullName.isEmpty || email.isEmpty) continue;
      if (_BulkTenantHelper.isHeaderValue(fullName, const ['nom complet', 'nom', 'full name'])) {
        continue;
      }

      final isLegacyFiveCol = headerMap == null &&
          cells.length >= 4 &&
          cells.length <= 5 &&
          RegExp(r'^(m|f|h|homme|femme|male|female)$', caseSensitive: false)
              .hasMatch(cells[3].trim());

      final phone = CsvHelper.readField(cells, headerMap, 'phone', fallbackIndex: 2);
      final subjects = isLegacyFiveCol
          ? (cells.length > 4 ? cells[4].trim() : '')
          : CsvHelper.readField(cells, headerMap, 'subjects', fallbackIndex: 3);
      final niveaux = isLegacyFiveCol
          ? ''
          : CsvHelper.readField(cells, headerMap, 'niveaux', fallbackIndex: 4);
      final classes = isLegacyFiveCol
          ? ''
          : CsvHelper.readField(cells, headerMap, 'classes', fallbackIndex: 5);
      final appVis = isLegacyFiveCol
          ? ''
          : CsvHelper.readField(cells, headerMap, 'visibleInStudentApp', fallbackIndex: 6);
      final genderRaw = isLegacyFiveCol
          ? cells[3].trim()
          : CsvHelper.readField(cells, headerMap, 'gender', fallbackIndex: 7);

      result.add({
        'fullName': fullName,
        'email': email,
        'phone': phone,
        'subject': subjects,
        'niveaux': niveaux,
        'classes': classes,
        'visibleInStudentApp': parseVisibleFlag(appVis) ? 'Oui' : 'Non',
        'gender': genderRaw.toUpperCase(),
      });
    }
    return result;
  }

  Future<({
    List<Map<String, dynamic>> subjects,
    List<Map<String, dynamic>> niveaux,
    List<Map<String, dynamic>> classes,
  })> _loadTemplateMetadata() async {
    final schoolId = await _BulkTenantHelper.resolveSchoolId();
    if (schoolId == null) {
      return (
        subjects: <Map<String, dynamic>>[],
        niveaux: <Map<String, dynamic>>[],
        classes: <Map<String, dynamic>>[],
      );
    }

    final supabase = Supabase.instance.client;
    try {
      final results = await Future.wait<dynamic>([
        supabase
            .from('subjects')
            .select('code, name')
            .eq('school_id', schoolId)
            .eq('is_active', true)
            .order('name'),
        supabase
            .from('niveaux')
            .select('id, code, name, cycle, display_order')
            .order('display_order'),
        supabase
            .from('classes')
            .select('name, niveaux(code, name)')
            .eq('school_id', schoolId)
            .eq('is_active', true)
            .order('name'),
        SchoolNiveauxScope.loadSignal(supabase, schoolId),
      ]);

      final subjects = List<Map<String, dynamic>>.from(results[0] as List);
      final rawNiveaux = List<Map<String, dynamic>>.from(results[1] as List);
      final classes = List<Map<String, dynamic>>.from(results[2] as List);
      final signal = results[3] as SchoolNiveauxSignal;
      final scopedNiveaux = SchoolNiveauxScope.filterRawNiveaux(rawNiveaux, signal)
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
      return (subjects: subjects, niveaux: scopedNiveaux, classes: classes);
    } catch (_) {
      return (
        subjects: <Map<String, dynamic>>[],
        niveaux: <Map<String, dynamic>>[],
        classes: <Map<String, dynamic>>[],
      );
    }
  }

  List<List<String>> _buildExampleRows(
    List<Map<String, dynamic>> subjects,
    List<Map<String, dynamic>> niveaux,
    List<Map<String, dynamic>> classes,
  ) {
    final exSub1 = subjects.isNotEmpty
        ? (subjects.first['name']?.toString() ?? 'Mathématiques')
        : 'Mathématiques';
    final exSub2 = subjects.length > 1
        ? (subjects[1]['name']?.toString() ?? 'Physique')
        : 'Français';
    final exNiv1 = niveaux.isNotEmpty
        ? (niveaux.first['code']?.toString() ?? '')
        : '4P';
    final exNiv2 = niveaux.length > 1
        ? (niveaux[1]['code']?.toString() ?? exNiv1)
        : exNiv1;
    final exCls1 = classes.isNotEmpty ? (classes.first['name']?.toString() ?? '') : '';
    final exCls2 = classes.length > 1 ? (classes[1]['name']?.toString() ?? '') : '';

    return [
      [
        'Karim Mansouri',
        'karim.mansouri@ecole.tn',
        '+216 55 111 222',
        '$exSub1, $exSub2',
        exNiv1,
        exCls1,
        'Oui',
        'M',
      ],
      [
        'Salma Gharbi',
        'salma.gharbi@ecole.tn',
        '+216 22 333 444',
        exSub2,
        exNiv2,
        exCls2,
        'Oui',
        'F',
      ],
    ];
  }

  Future<void> _downloadTemplate() async {
    final meta = await _loadTemplateMetadata();
    final exampleRows = _buildExampleRows(meta.subjects, meta.niveaux, meta.classes);

    await AdminBulkImportView.saveExcelWorkbook(
      fileName: 'modele_import_professeurs.xlsx',
      primarySheet: BulkImportSheetData(
        name: 'Professeurs',
        headers: templateHeaders,
        rows: exampleRows,
      ),
      referenceSheets: [
        if (meta.subjects.isNotEmpty)
          BulkImportSheetData(
            name: 'Matières',
            headers: const ['Code Matière', 'Nom de la Matière'],
            rows: meta.subjects
                .map((s) => [s['code']?.toString() ?? '', s['name']?.toString() ?? ''])
                .toList(),
          ),
        if (meta.niveaux.isNotEmpty)
          BulkImportSheetData(
            name: 'Niveaux',
            headers: const ['Code Niveau', 'Nom du Niveau'],
            rows: meta.niveaux
                .map((n) => [
                      n['code']?.toString() ?? '',
                      formatNiveauFullName(
                        n['name']?.toString(),
                        code: n['code']?.toString(),
                      ),
                    ])
                .toList(),
          ),
        if (meta.classes.isNotEmpty)
          BulkImportSheetData(
            name: 'Classes',
            headers: const ['Classe', 'Niveau'],
            rows: meta.classes.map((c) {
              final niv = c['niveaux'] as Map<String, dynamic>?;
              return [
                c['name']?.toString() ?? '',
                niv?['code']?.toString() ?? niv?['name']?.toString() ?? '',
              ];
            }).toList(),
          ),
      ],
    );
  }

  Future<void> _downloadCsvTemplate() async {
    final meta = await _loadTemplateMetadata();
    final exampleRows = _buildExampleRows(meta.subjects, meta.niveaux, meta.classes);
    await AdminBulkImportView.saveCsvTemplate(
      fileName: 'modele_import_professeurs.csv',
      headers: templateHeaders,
      rows: exampleRows,
    );
  }

  String? _normalizeTeacherGender(String raw) {
    final g = raw.trim().toLowerCase();
    if (g.isEmpty) return null;
    if (g == 'm' || g == 'h' || g == 'male' || g == 'homme' || g == 'masculin') {
      return 'M';
    }
    if (g == 'f' || g == 'female' || g == 'femme' || g == 'féminin' || g == 'feminin') {
      return 'F';
    }
    return null;
  }

  Future<BulkImportExecutionResult> _importTeachers(
    List<Map<String, String>> items,
    void Function(String) onStatus,
  ) async {
    final schoolId = await _BulkTenantHelper.resolveSchoolId();
    if (schoolId == null) {
      throw Exception('Impossible de déterminer l\'établissement actuel.');
    }

    onStatus('Chargement des matières, niveaux et classes...');
    final supabase = Supabase.instance.client;
    final metaFutures = await Future.wait<dynamic>([
      supabase
          .from('subjects')
          .select('id, code, name, name_ar, name_en')
          .eq('school_id', schoolId)
          .eq('is_active', true),
      supabase
          .from('niveaux')
          .select('id, code, name')
          .order('display_order'),
      supabase
          .from('classes')
          .select('id, name, niveau_id')
          .eq('school_id', schoolId)
          .eq('is_active', true),
      SchoolNiveauxScope.loadSignal(supabase, schoolId),
    ]);

    final subjects = List<Map<String, dynamic>>.from(metaFutures[0] as List);
    final rawNiveaux = List<Map<String, dynamic>>.from(metaFutures[1] as List);
    final classes = List<Map<String, dynamic>>.from(metaFutures[2] as List);
    final signal = metaFutures[3] as SchoolNiveauxSignal;
    final scopedNiveaux = SchoolNiveauxScope.filterRawNiveaux(rawNiveaux, signal);

    final subjectIdByLookup = <String, String>{};
    for (final s in subjects) {
      final id = s['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      for (final rawKey in [
        s['code']?.toString(),
        s['name']?.toString(),
        s['name_ar']?.toString(),
        s['name_en']?.toString(),
      ]) {
        final key = _BulkTenantHelper.normalize(rawKey ?? '');
        if (key.isNotEmpty) subjectIdByLookup[key] = id;
      }
    }

    final niveauIdByLookup = <String, String>{};
    for (final n in scopedNiveaux) {
      final id = n['id']?.toString() ?? '';
      final code = n['code']?.toString() ?? '';
      final name = n['name']?.toString() ?? '';
      if (id.isEmpty) continue;
      if (code.isNotEmpty) {
        niveauIdByLookup[_BulkTenantHelper.normalize(code)] = id;
        final shortLabel = formatNiveauCodeShort(code);
        if (shortLabel != null && shortLabel.isNotEmpty) {
          niveauIdByLookup[_BulkTenantHelper.normalize(shortLabel)] = id;
        }
      }
      if (name.isNotEmpty) {
        niveauIdByLookup[_BulkTenantHelper.normalize(name)] = id;
        niveauIdByLookup[
          _BulkTenantHelper.normalize(formatNiveauFullName(name, code: code))
        ] = id;
      }
    }

    final classByLookup = <String, Map<String, dynamic>>{};
    for (final c in classes) {
      final id = c['id']?.toString() ?? '';
      final name = _BulkTenantHelper.normalize(c['name']?.toString() ?? '');
      if (id.isNotEmpty && name.isNotEmpty) {
        classByLookup[name] = c;
        classByLookup[name.replaceAll(RegExp(r'[\s\-_]'), '')] = c;
      }
    }

    var success = 0;
    var fail = 0;
    final errors = <String>[];
    final created = <Map<String, String>>[];

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final fullName = item['fullName']?.trim() ?? '';
      final email = item['email']?.trim() ?? '';
      final phone = item['phone']?.trim() ?? '';
      final gender = _normalizeTeacherGender(item['gender'] ?? '');
      final subjectRaw = item['subject']?.trim() ?? '';
      final niveauxRaw = item['niveaux']?.trim() ?? '';
      final classesRaw = item['classes']?.trim() ?? '';
      final visibleInApp = parseVisibleFlag(item['visibleInStudentApp'] ?? 'Oui');

      onStatus('Création ${i + 1}/${items.length} : $fullName...');

      try {
        final password = _BulkTenantHelper.generatePassword(seedSalt: i + 1);
        final createResult = await UserManagementService.createUser(
          email: email,
          password: password,
          fullName: fullName,
          role: 'teacher',
          phone: phone.isEmpty ? null : phone,
          gender: gender,
          schoolId: schoolId,
          visibleInStudentApp: visibleInApp,
        );

        final newTeacherId = (createResult['user'] as Map)['id'] as String;

        // Update optional gender, visible_in_student_app & initial_password on users row
        try {
          final updates = <String, dynamic>{
            'initial_password': password,
            'visible_in_student_app': visibleInApp,
            if (gender != null) 'gender': gender,
          };
          await SupabaseConfig.adminClient
              .from('users')
              .update(updates)
              .eq('id', newTeacherId)
              .eq('school_id', schoolId);
        } catch (_) {}

        // Resolve subjects
        final matchedSubjectIds = <String>[];
        final unknownSubjects = <String>[];
        if (subjectRaw.isNotEmpty) {
          final parts = subjectRaw
              .split(RegExp(r'[,;|/+]'))
              .map((p) => p.trim())
              .where((p) => p.isNotEmpty);
          for (final part in parts) {
            final subId = subjectIdByLookup[_BulkTenantHelper.normalize(part)];
            if (subId != null) {
              if (!matchedSubjectIds.contains(subId)) matchedSubjectIds.add(subId);
            } else {
              unknownSubjects.add(part);
            }
          }
        }
        if (unknownSubjects.isNotEmpty) {
          errors.add(
            '$email : Matière(s) introuvable(s) dans cet établissement (${unknownSubjects.join(', ')})',
          );
        }

        // Resolve optional niveaux & classes
        final matchedNiveauIds = <String>[];
        if (niveauxRaw.isNotEmpty) {
          final parts = niveauxRaw
              .split(RegExp(r'[,;|/]'))
              .map((p) => p.trim())
              .where((p) => p.isNotEmpty);
          for (final part in parts) {
            final nId = niveauIdByLookup[_BulkTenantHelper.normalize(part)];
            if (nId != null && !matchedNiveauIds.contains(nId)) {
              matchedNiveauIds.add(nId);
            }
          }
        }

        final matchedClasses = <Map<String, dynamic>>[];
        if (classesRaw.isNotEmpty) {
          final parts = classesRaw
              .split(RegExp(r'[,;|]'))
              .map((p) => p.trim())
              .where((p) => p.isNotEmpty);
          for (final part in parts) {
            final norm = _BulkTenantHelper.normalize(part);
            final cls = classByLookup[norm] ??
                classByLookup[norm.replaceAll(RegExp(r'[\s\-_]'), '')];
            if (cls != null) {
              matchedClasses.add(cls);
            }
          }
        }

        // Insert teacher assignments for all matched subjects
        if (matchedSubjectIds.isNotEmpty) {
          final rows = <Map<String, dynamic>>[];
          for (final subId in matchedSubjectIds) {
            if (matchedClasses.isNotEmpty) {
              for (final cls in matchedClasses) {
                rows.add({
                  'school_id': schoolId,
                  'teacher_id': newTeacherId,
                  'subject_id': subId,
                  'niveau_id': cls['niveau_id'],
                  'class_id': cls['id'],
                  'is_active': true,
                });
              }
            } else if (matchedNiveauIds.isNotEmpty) {
              for (final nId in matchedNiveauIds) {
                rows.add({
                  'school_id': schoolId,
                  'teacher_id': newTeacherId,
                  'subject_id': subId,
                  'niveau_id': nId,
                  'is_active': true,
                });
              }
            } else {
              rows.add({
                'school_id': schoolId,
                'teacher_id': newTeacherId,
                'subject_id': subId,
                'is_active': true,
              });
            }
          }
          if (rows.isNotEmpty) {
            await SupabaseConfig.adminClient.from('teacher_assignments').insert(rows);
          }
        }

        created.add({
          'fullName': fullName,
          'email': email,
          'password': password,
          'extra': subjectRaw,
        });
        success++;
      } catch (e) {
        fail++;
        errors.add(
          '$email : ${UserFriendlyError.format(e, fallback: 'Impossible de créer ce professeur.')}',
        );
      }
    }

    return BulkImportExecutionResult(
      successCount: success,
      failCount: fail,
      errors: errors,
      createdCredentials: created,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AdminBulkImportView(
      subtitle:
          'Ajoutez plusieurs professeurs simultanément depuis un fichier Excel (.xlsx) ou CSV (.csv)',
      itemSingularLabel: 'professeur',
      itemPluralLabel: 'professeurs',
      onBack: onBack,
      showCredentialsSection: true,
      credentialsExportPrefix: 'identifiants_professeurs',
      credentialsExtraHeader: 'Matières',
      requiredColumns: const [
        BulkImportColumnSpec(
          label: 'Nom complet',
          badge: 'REQUIS',
          isRequired: true,
        ),
        BulkImportColumnSpec(
          label: 'Email',
          badge: 'UNIQUE',
          isRequired: true,
        ),
        BulkImportColumnSpec(
          label: 'Téléphone',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
        BulkImportColumnSpec(
          label: 'Matières',
          badge: 'MULTI (ex: Math, Phys)',
          isRequired: false,
        ),
        BulkImportColumnSpec(
          label: 'Niveaux / Classes',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
        BulkImportColumnSpec(
          label: 'App Élève / Genre',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
      ],
      previewColumns: const [
        'Nom complet',
        'Email',
        'Téléphone',
        'Matières',
        'Niveaux',
        'Classes',
        'App Élève',
        'Genre',
      ],
      previewRows: const [
        [
          'Karim Mansouri',
          'karim.mansouri@ecole.tn',
          '+216 55 111 222',
          'Mathématiques, Physique',
          '4P',
          '4ème A',
          'Oui',
          'M',
        ],
        [
          'Salma Gharbi',
          'salma.gharbi@ecole.tn',
          '+216 22 333 444',
          'Français',
          '3P',
          '3ème B',
          'Oui',
          'F',
        ],
      ],
      onDownloadTemplate: _downloadTemplate,
      onDownloadCsvTemplate: _downloadCsvTemplate,
      parseCells: (_) => null,
      parseTable: parseTeacherRows,
      itemTitleBuilder: (item) => item['fullName'] ?? '',
      itemSubtitleBuilder: (item) => item['email'] ?? '',
      itemMetaBuilder: (item) {
        final parts = <String>[];
        if ((item['subject'] ?? '').isNotEmpty) {
          parts.add('Matières: ${item['subject']}');
        }
        if ((item['niveaux'] ?? '').isNotEmpty) {
          parts.add('Niveaux: ${item['niveaux']}');
        }
        if ((item['classes'] ?? '').isNotEmpty) {
          parts.add('Classes: ${item['classes']}');
        }
        if ((item['phone'] ?? '').isNotEmpty) {
          parts.add('Tél: ${item['phone']}');
        }
        return parts.isEmpty ? null : parts.join(' • ');
      },
      itemBadgeBuilder: (_) => 'Professeur',
      itemIconBuilder: (item) =>
          (item['gender'] == 'F') ? Icons.female_rounded : Icons.person_outline_rounded,
      onImport: _importTeachers,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 2. CLASSES BULK IMPORT
// ═══════════════════════════════════════════════════════════════════════════

class ClassesBulkImportView extends StatelessWidget {
  final VoidCallback onBack;

  const ClassesBulkImportView({
    super.key,
    required this.onBack,
  });

  static String _canonicalSectionCode(String raw) {
    final code = raw.trim().toUpperCase();
    switch (code) {
      case 'T':
      case 'TECH':
        return 'ST';
      case 'E':
      case 'ECO':
        return 'EG';
      case 'I':
      case 'INFO':
        return 'SI';
      default:
        return code;
    }
  }

  Future<void> _downloadTemplate() async {
    List<Map<String, dynamic>> niveaux = [];
    List<Map<String, dynamic>> sections = [];
    try {
      final nivResp = await Supabase.instance.client
          .from('niveaux')
          .select('code, name, has_sections')
          .order('display_order');
      niveaux = List<Map<String, dynamic>>.from(nivResp as List);

      final secResp = await Supabase.instance.client
          .from('sections')
          .select('code, name')
          .order('display_order');
      sections = List<Map<String, dynamic>>.from(secResp as List);
    } catch (_) {}

    await AdminBulkImportView.saveExcelWorkbook(
      fileName: 'modele_import_classes.xlsx',
      primarySheet: const BulkImportSheetData(
        name: 'Classes',
        headers: [
          'Nom de la classe *',
          'Niveau *',
          'Filière',
          'Salle',
          'Capacité',
        ],
        rows: [
          ['7ème B1', '7B', '', 'Salle 101', '30'],
          ['3ème Math 1', '3S', 'M', 'Salle 204', '32'],
        ],
      ),
      referenceSheets: [
        if (niveaux.isNotEmpty)
          BulkImportSheetData(
            name: 'Niveaux',
            headers: const ['Code Niveau', 'Nom du Niveau', 'Avec Filière'],
            rows: niveaux
                .map(
                  (n) => [
                    n['code']?.toString() ?? '',
                    n['name']?.toString() ?? '',
                    n['has_sections'] == true ? 'Oui' : 'Non',
                  ],
                )
                .toList(),
          ),
        if (sections.isNotEmpty)
          BulkImportSheetData(
            name: 'Filières',
            headers: const ['Code Filière', 'Nom de la Filière'],
            rows: sections
                .map(
                  (s) => [
                    s['code']?.toString() ?? '',
                    s['name']?.toString() ?? '',
                  ],
                )
                .toList(),
          ),
      ],
    );
  }

  Future<BulkImportExecutionResult> _importClasses(
    List<Map<String, String>> items,
    void Function(String) onStatus,
  ) async {
    final schoolId = await _BulkTenantHelper.resolveSchoolId();
    if (schoolId == null) {
      throw Exception('Impossible de déterminer l\'établissement actuel.');
    }

    onStatus('Chargement des niveaux et filières...');
    final client = Supabase.instance.client;
    final signalFuture = SchoolNiveauxScope.loadSignal(client, schoolId);
    final results = await Future.wait<dynamic>([
      client.from('niveaux').select('id, code, name'),
      client.from('sections').select('id, code, name'),
      client.from('classes').select('id, name').eq('school_id', schoolId),
    ]);
    final signal = await signalFuture;

    final rawNiveaux = List<Map<String, dynamic>>.from(results[0] as List);
    final niveaux = SchoolNiveauxScope.filterRawNiveaux(rawNiveaux, signal);
    final sections = List<Map<String, dynamic>>.from(results[1] as List);
    final existingClasses = List<Map<String, dynamic>>.from(results[2] as List);

    final niveauLookup = <String, String>{};
    for (final n in niveaux) {
      final id = n['id']?.toString() ?? '';
      final code = _BulkTenantHelper.normalize(n['code']?.toString() ?? '');
      final name = _BulkTenantHelper.normalize(n['name']?.toString() ?? '');
      if (id.isNotEmpty) {
        if (code.isNotEmpty) niveauLookup[code] = id;
        if (name.isNotEmpty) niveauLookup[name] = id;
      }
    }

    final sectionLookup = <String, String>{};
    for (final s in sections) {
      final id = s['id']?.toString() ?? '';
      final code = _canonicalSectionCode(s['code']?.toString() ?? '');
      final name = _BulkTenantHelper.normalize(s['name']?.toString() ?? '');
      if (id.isNotEmpty) {
        if (code.isNotEmpty) sectionLookup[code] = id;
        if (name.isNotEmpty) sectionLookup[name] = id;
      }
    }

    final existingNames = existingClasses
        .map((c) => _BulkTenantHelper.normalize(c['name']?.toString() ?? ''))
        .where((n) => n.isNotEmpty)
        .toSet();

    var success = 0;
    var fail = 0;
    final errors = <String>[];

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final name = item['name']?.trim() ?? '';
      final niveauRaw = item['niveau']?.trim() ?? '';
      final sectionRaw = item['section']?.trim() ?? '';
      final roomRaw = item['room']?.trim() ?? '';
      final capacityRaw = item['capacity']?.trim() ?? '';

      onStatus('Importation ${i + 1}/${items.length} : $name...');

      try {
        final normName = _BulkTenantHelper.normalize(name);
        if (existingNames.contains(normName)) {
          throw Exception('Cette classe existe déjà.');
        }

        final niveauId = niveauLookup[_BulkTenantHelper.normalize(niveauRaw)];
        if (niveauId == null) {
          throw Exception('Niveau introuvable : "$niveauRaw".');
        }

        String? sectionId;
        if (sectionRaw.isNotEmpty) {
          sectionId = sectionLookup[_canonicalSectionCode(sectionRaw)] ??
              sectionLookup[_BulkTenantHelper.normalize(sectionRaw)];
          if (sectionId == null) {
            throw Exception('Filière introuvable : "$sectionRaw".');
          }
        }

        int? capacity;
        if (capacityRaw.isNotEmpty) {
          final parsedCap = double.tryParse(capacityRaw.replaceAll(',', '.'));
          capacity = parsedCap?.round();
        }

        await client.from('classes').insert({
          'school_id': schoolId,
          'name': name,
          'niveau_id': niveauId,
          'section_id': sectionId,
          'room': roomRaw.isEmpty ? null : roomRaw,
          'capacity': capacity,
        });

        existingNames.add(normName);
        success++;
      } catch (e) {
        fail++;
        errors.add(
          '$name : ${UserFriendlyError.format(e, fallback: 'Impossible de créer cette classe.')}',
        );
      }
    }

    return BulkImportExecutionResult(
      successCount: success,
      failCount: fail,
      errors: errors,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AdminBulkImportView(
      subtitle:
          'Ajoutez plusieurs classes simultanément depuis un fichier Excel (.xlsx) ou CSV',
      itemSingularLabel: 'classe',
      itemPluralLabel: 'classes',
      onBack: onBack,
      requiredColumns: const [
        BulkImportColumnSpec(
          label: 'Nom de la classe',
          badge: 'REQUIS',
          isRequired: true,
        ),
        BulkImportColumnSpec(
          label: 'Niveau',
          badge: 'REQUIS',
          isRequired: true,
        ),
        BulkImportColumnSpec(
          label: 'Filière',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
        BulkImportColumnSpec(
          label: 'Salle',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
        BulkImportColumnSpec(
          label: 'Capacité',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
      ],
      previewColumns: const [
        'Nom de la classe',
        'Niveau',
        'Filière',
        'Salle',
        'Capacité',
      ],
      previewRows: const [
        ['7ème B1', '7B', '—', 'Salle 101', '30'],
        ['3ème Math 1', '3S', 'M', 'Salle 204', '32'],
      ],
      onDownloadTemplate: _downloadTemplate,
      parseCells: (cells) {
        if (cells.length < 2) return null;
        final name = cells[0].trim();
        final niveau = cells[1].trim();
        if (name.isEmpty || niveau.isEmpty) return null;
        if (_BulkTenantHelper.isHeaderValue(
          name,
          const ['nom de la classe', 'classe', 'nom'],
        )) {
          return null;
        }
        return {
          'name': name,
          'niveau': niveau,
          'section': cells.length > 2 ? cells[2].trim() : '',
          'room': cells.length > 3 ? cells[3].trim() : '',
          'capacity': cells.length > 4 ? cells[4].trim() : '',
        };
      },
      itemTitleBuilder: (item) => item['name'] ?? '',
      itemSubtitleBuilder: (item) {
        final niv = item['niveau'] ?? '';
        final sec = item['section'] ?? '';
        return sec.isNotEmpty ? 'Niveau: $niv • Filière: $sec' : 'Niveau: $niv';
      },
      itemMetaBuilder: (item) {
        final room = item['room'] ?? '';
        final cap = item['capacity'] ?? '';
        if (room.isNotEmpty && cap.isNotEmpty) return '$room • Capacité: $cap';
        if (room.isNotEmpty) return room;
        if (cap.isNotEmpty) return 'Capacité: $cap';
        return null;
      },
      itemBadgeBuilder: (item) => item['niveau'] ?? 'Classe',
      itemIconBuilder: (_) => Icons.class_outlined,
      onImport: _importClasses,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 3. SUBJECTS / MATIÈRES BULK IMPORT
// ═══════════════════════════════════════════════════════════════════════════

class SubjectsBulkImportView extends StatelessWidget {
  final VoidCallback onBack;

  const SubjectsBulkImportView({
    super.key,
    required this.onBack,
  });

  static String _generateSubjectCode(String name, Set<String> usedCodes) {
    final cleaned = _BulkTenantHelper.normalize(name)
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .trim();
    final words = cleaned
        .split(RegExp(r'\s+'))
        .where((w) => w.length > 2 || RegExp(r'^\d+$').hasMatch(w))
        .toList();

    String base;
    if (words.isEmpty) {
      final raw = cleaned.replaceAll(' ', '').toUpperCase();
      base = raw.length >= 4 ? raw.substring(0, 4) : raw.padRight(3, 'X');
    } else if (words.length == 1) {
      final w = words.first.toUpperCase();
      base = w.length >= 4 ? w.substring(0, 4) : w;
    } else {
      base = words.map((w) => w[0].toUpperCase()).join();
      if (base.length < 2) {
        base = words.first.toUpperCase();
      }
    }

    var candidate = base;
    var suffix = 2;
    while (usedCodes.contains(candidate.toUpperCase())) {
      candidate = '$base$suffix';
      suffix++;
    }
    return candidate.toUpperCase();
  }

  Future<void> _downloadTemplate() async {
    await AdminBulkImportView.saveExcelWorkbook(
      fileName: 'modele_import_matieres.xlsx',
      primarySheet: const BulkImportSheetData(
        name: 'Matières',
        headers: [
          'Nom de la matière *',
          'Code',
          'Coefficient',
          'Catégorie',
          'Nom arabe',
        ],
        rows: [
          ['Mathématiques', 'MATH', '4', 'Sciences', 'الرياضيات'],
          ['Sciences Physiques', 'PHY', '4', 'Sciences', 'العلوم الفيزيائية'],
        ],
      ),
    );
  }

  Future<BulkImportExecutionResult> _importSubjects(
    List<Map<String, String>> items,
    void Function(String) onStatus,
  ) async {
    final schoolId = await _BulkTenantHelper.resolveSchoolId();
    if (schoolId == null) {
      throw Exception('Impossible de déterminer l\'établissement actuel.');
    }

    onStatus('Vérification des matières existantes...');
    final client = Supabase.instance.client;
    final existingResp = await client
        .from('subjects')
        .select('id, code, name')
        .eq('school_id', schoolId);
    final existing = List<Map<String, dynamic>>.from(existingResp as List);

    final usedCodes = existing
        .map((s) => (s['code']?.toString() ?? '').trim().toUpperCase())
        .where((c) => c.isNotEmpty)
        .toSet();
    final existingByName = <String, String>{};
    for (final s in existing) {
      final id = s['id']?.toString() ?? '';
      final normName = _BulkTenantHelper.normalize(s['name']?.toString() ?? '');
      if (id.isNotEmpty && normName.isNotEmpty) {
        existingByName[normName] = id;
      }
    }

    var success = 0;
    var fail = 0;
    final errors = <String>[];

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final name = item['name']?.trim() ?? '';
      final codeRaw = item['code']?.trim().toUpperCase() ?? '';
      final coefRaw = item['coefficient']?.trim() ?? '';
      final categoryRaw = item['category']?.trim() ?? '';
      final nameArRaw = item['nameAr']?.trim() ?? '';

      onStatus('Importation ${i + 1}/${items.length} : $name...');

      try {
        final coef = coefRaw.isEmpty
            ? 1.0
            : (double.tryParse(coefRaw.replaceAll(',', '.')) ?? 1.0);
        final code = codeRaw.isNotEmpty
            ? codeRaw
            : _generateSubjectCode(name, usedCodes);

        final normName = _BulkTenantHelper.normalize(name);
        final existingId = existingByName[normName];

        if (existingId != null) {
          await client.from('subjects').update({
            'name': name,
            if (codeRaw.isNotEmpty) 'code': codeRaw,
            'default_coefficient': coef,
            if (categoryRaw.isNotEmpty) 'category': categoryRaw,
            if (nameArRaw.isNotEmpty) 'name_ar': nameArRaw,
            'is_active': true,
          }).eq('id', existingId).eq('school_id', schoolId);
        } else {
          await client.from('subjects').insert({
            'school_id': schoolId,
            'name': name,
            'code': code,
            'default_coefficient': coef,
            'category': categoryRaw.isEmpty ? null : categoryRaw,
            'name_ar': nameArRaw.isEmpty ? null : nameArRaw,
            'is_active': true,
          });
          usedCodes.add(code);
          existingByName[normName] = 'created_$i';
        }
        success++;
      } catch (e) {
        fail++;
        errors.add(
          '$name : ${UserFriendlyError.format(e, fallback: 'Impossible d\'importer cette matière.')}',
        );
      }
    }

    return BulkImportExecutionResult(
      successCount: success,
      failCount: fail,
      errors: errors,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AdminBulkImportView(
      subtitle:
          'Ajoutez plusieurs matières simultanément depuis un fichier Excel (.xlsx) ou CSV',
      itemSingularLabel: 'matière',
      itemPluralLabel: 'matières',
      onBack: onBack,
      requiredColumns: const [
        BulkImportColumnSpec(
          label: 'Nom de la matière',
          badge: 'REQUIS',
          isRequired: true,
        ),
        BulkImportColumnSpec(
          label: 'Code',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
        BulkImportColumnSpec(
          label: 'Coefficient',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
        BulkImportColumnSpec(
          label: 'Catégorie',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
        BulkImportColumnSpec(
          label: 'Nom arabe',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
      ],
      previewColumns: const [
        'Nom de la matière',
        'Code',
        'Coefficient',
        'Catégorie',
        'Nom arabe',
      ],
      previewRows: const [
        ['Mathématiques', 'MATH', '4', 'Sciences', 'الرياضيات'],
        ['Sciences Physiques', 'PHY', '4', 'Sciences', 'العلوم الفيزيائية'],
      ],
      onDownloadTemplate: _downloadTemplate,
      parseCells: (cells) {
        if (cells.isEmpty) return null;
        final name = cells[0].trim();
        if (name.isEmpty) return null;
        if (_BulkTenantHelper.isHeaderValue(
          name,
          const ['nom de la matiere', 'matiere', 'nom'],
        )) {
          return null;
        }
        return {
          'name': name,
          'code': cells.length > 1 ? cells[1].trim() : '',
          'coefficient': cells.length > 2 ? cells[2].trim() : '',
          'category': cells.length > 3 ? cells[3].trim() : '',
          'nameAr': cells.length > 4 ? cells[4].trim() : '',
        };
      },
      itemTitleBuilder: (item) => item['name'] ?? '',
      itemSubtitleBuilder: (item) {
        final code = item['code'] ?? '';
        final coef = item['coefficient'] ?? '';
        final parts = <String>[
          if (code.isNotEmpty) 'Code: $code',
          'Coef: ${coef.isEmpty ? '1' : coef}',
        ];
        return parts.join(' • ');
      },
      itemMetaBuilder: (item) {
        final cat = item['category'] ?? '';
        final ar = item['nameAr'] ?? '';
        if (cat.isNotEmpty && ar.isNotEmpty) return '$cat • $ar';
        if (cat.isNotEmpty) return cat;
        if (ar.isNotEmpty) return ar;
        return null;
      },
      itemBadgeBuilder: (item) =>
          (item['code']?.isNotEmpty == true) ? item['code']! : 'Matière',
      itemIconBuilder: (_) => Icons.menu_book_rounded,
      onImport: _importSubjects,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 4. ABSENCES BULK IMPORT
// ═══════════════════════════════════════════════════════════════════════════

class AbsencesBulkImportView extends StatelessWidget {
  final VoidCallback onBack;

  const AbsencesBulkImportView({
    super.key,
    required this.onBack,
  });

  Future<
      ({
        String schoolId,
        List<Map<String, dynamic>> enrollments,
        List<Map<String, dynamic>> subjects,
        List<Map<String, dynamic>> offerings,
      })> _loadSchoolContext() async {
    final schoolId = await _BulkTenantHelper.resolveSchoolId();
    if (schoolId == null) {
      throw Exception('Impossible de déterminer l\'établissement actuel.');
    }

    final client = Supabase.instance.client;
    final classesResp = await client
        .from('classes')
        .select('id, name')
        .eq('school_id', schoolId);
    final classes = List<Map<String, dynamic>>.from(classesResp as List);
    final classIds = classes.map((c) => c['id'].toString()).toList();
    final classNameById = {
      for (final c in classes) c['id'].toString(): c['name']?.toString() ?? '',
    };

    if (classIds.isEmpty) {
      return (
        schoolId: schoolId,
        enrollments: <Map<String, dynamic>>[],
        subjects: <Map<String, dynamic>>[],
        offerings: <Map<String, dynamic>>[],
      );
    }

    final parallel = await Future.wait<dynamic>([
      client
          .from('enrollments')
          .select('id, user_id, class_id, student_code, users(id, full_name, email, student_code)')
          .inFilter('class_id', classIds)
          .eq('is_active', true),
      client
          .from('subjects')
          .select('id, code, name')
          .eq('school_id', schoolId)
          .eq('is_active', true)
          .order('name'),
      client
          .from('subject_offerings')
          .select('id, class_id, subject_id, subjects(id, code, name)')
          .inFilter('class_id', classIds),
    ]);

    final enrollments = List<Map<String, dynamic>>.from(parallel[0] as List);
    for (final e in enrollments) {
      e['class_name'] = classNameById[e['class_id']?.toString() ?? ''] ?? '';
    }

    return (
      schoolId: schoolId,
      enrollments: enrollments,
      subjects: List<Map<String, dynamic>>.from(parallel[1] as List),
      offerings: List<Map<String, dynamic>>.from(parallel[2] as List),
    );
  }

  Future<void> _downloadTemplate() async {
    List<List<String>> studentRefRows = [];
    List<List<String>> subjectRefRows = [];
    String exStudent1 = 'ahmed.benali@example.com';
    String exStudent2 = 'STU-2026-0001';
    String exSubject1 = 'Mathématiques';

    try {
      final ctx = await _loadSchoolContext();
      for (final e in ctx.enrollments) {
        final u = e['users'] as Map<String, dynamic>?;
        final email = u?['email']?.toString() ?? '';
        final code = e['student_code']?.toString() ??
            u?['student_code']?.toString() ??
            '';
        final name = u?['full_name']?.toString() ?? '';
        final className = e['class_name']?.toString() ?? '';
        studentRefRows.add([email, code, name, className]);
      }
      if (studentRefRows.isNotEmpty) {
        exStudent1 = studentRefRows.first[0].isNotEmpty
            ? studentRefRows.first[0]
            : studentRefRows.first[2];
        if (studentRefRows.length > 1) {
          exStudent2 = studentRefRows[1][1].isNotEmpty
              ? studentRefRows[1][1]
              : (studentRefRows[1][0].isNotEmpty
                  ? studentRefRows[1][0]
                  : studentRefRows[1][2]);
        }
      }
      for (final s in ctx.subjects) {
        subjectRefRows.add([
          s['code']?.toString() ?? '',
          s['name']?.toString() ?? '',
        ]);
      }
      if (subjectRefRows.isNotEmpty && subjectRefRows.first[1].isNotEmpty) {
        exSubject1 = subjectRefRows.first[1];
      }
    } catch (_) {}

    await AdminBulkImportView.saveExcelWorkbook(
      fileName: 'modele_import_absences.xlsx',
      primarySheet: BulkImportSheetData(
        name: 'Absences',
        headers: const [
          'Étudiant (Email ou Code) *',
          'Date *',
          'Heures',
          'Matière',
          'Justifié',
          'Motif',
        ],
        rows: [
          [exStudent1, '15/10/2026', '2', exSubject1, 'Non', ''],
          [exStudent2, '16/10/2026', '1', exSubject1, 'Oui', 'Certificat médical'],
        ],
      ),
      referenceSheets: [
        if (studentRefRows.isNotEmpty)
          BulkImportSheetData(
            name: 'Étudiants',
            headers: const ['Email', 'Code Étudiant', 'Nom complet', 'Classe'],
            rows: studentRefRows,
          ),
        if (subjectRefRows.isNotEmpty)
          BulkImportSheetData(
            name: 'Matières',
            headers: const ['Code Matière', 'Nom de la Matière'],
            rows: subjectRefRows,
          ),
      ],
    );
  }

  bool _parseJustified(String raw) {
    final norm = _BulkTenantHelper.normalize(raw);
    return norm == 'oui' ||
        norm == 'yes' ||
        norm == 'true' ||
        norm == '1' ||
        norm == 'justifie' ||
        norm == 'justifiee';
  }

  Future<BulkImportExecutionResult> _importAbsences(
    List<Map<String, String>> items,
    void Function(String) onStatus,
  ) async {
    onStatus('Chargement des inscriptions et matières...');
    final ctx = await _loadSchoolContext();

    final enrollmentLookup = <String, Map<String, dynamic>>{};
    for (final e in ctx.enrollments) {
      final u = e['users'] as Map<String, dynamic>?;
      final email = _BulkTenantHelper.normalize(u?['email']?.toString() ?? '');
      final code1 =
          _BulkTenantHelper.normalize(e['student_code']?.toString() ?? '');
      final code2 =
          _BulkTenantHelper.normalize(u?['student_code']?.toString() ?? '');
      final name =
          _BulkTenantHelper.normalize(u?['full_name']?.toString() ?? '');

      if (email.isNotEmpty) enrollmentLookup[email] = e;
      if (code1.isNotEmpty) enrollmentLookup[code1] = e;
      if (code2.isNotEmpty) enrollmentLookup[code2] = e;
      if (name.isNotEmpty) enrollmentLookup.putIfAbsent(name, () => e);
    }

    // Map (classId|subjectNorm) -> subject_offering_id
    final offeringByClassSubject = <String, String>{};
    for (final o in ctx.offerings) {
      final oid = o['id']?.toString() ?? '';
      final cid = o['class_id']?.toString() ?? '';
      final subj = o['subjects'] as Map<String, dynamic>?;
      final code = _BulkTenantHelper.normalize(subj?['code']?.toString() ?? '');
      final name = _BulkTenantHelper.normalize(subj?['name']?.toString() ?? '');
      if (oid.isNotEmpty && cid.isNotEmpty) {
        if (code.isNotEmpty) offeringByClassSubject['$cid|$code'] = oid;
        if (name.isNotEmpty) offeringByClassSubject['$cid|$name'] = oid;
      }
    }

    var success = 0;
    var fail = 0;
    final errors = <String>[];
    final client = Supabase.instance.client;

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final studentKey = item['student']?.trim() ?? '';
      final dateRaw = item['date']?.trim() ?? '';
      final hoursRaw = item['hours']?.trim() ?? '';
      final subjectRaw = item['subject']?.trim() ?? '';
      final justifiedRaw = item['justified']?.trim() ?? '';
      final reasonRaw = item['reason']?.trim() ?? '';

      onStatus('Importation ${i + 1}/${items.length} : $studentKey...');

      try {
        final enrollment =
            enrollmentLookup[_BulkTenantHelper.normalize(studentKey)];
        if (enrollment == null) {
          throw Exception(
            'Étudiant inscrit introuvable pour "$studentKey".',
          );
        }

        final isoDate = _BulkTenantHelper.parseIsoDate(dateRaw);
        if (isoDate == null) {
          throw Exception(
            'Date invalide "$dateRaw" (attendu JJ/MM/AAAA ou AAAA-MM-JJ).',
          );
        }

        final hours = hoursRaw.isEmpty
            ? 2.0
            : (double.tryParse(hoursRaw.replaceAll(',', '.')) ?? 2.0);
        if (hours <= 0) {
          throw Exception('Nombre d\'heures invalide : "$hoursRaw".');
        }

        final classId = enrollment['class_id']?.toString() ?? '';
        String? subjectOfferingId;
        if (subjectRaw.isNotEmpty && classId.isNotEmpty) {
          final normSub = _BulkTenantHelper.normalize(subjectRaw);
          subjectOfferingId = offeringByClassSubject['$classId|$normSub'];
        }

        await client.from('absence_records').insert({
          'school_id': ctx.schoolId,
          'student_id': enrollment['user_id'],
          'enrollment_id': enrollment['id'],
          'subject_offering_id': subjectOfferingId,
          'date': isoDate,
          'hours_absent': hours,
          'justified': _parseJustified(justifiedRaw),
          'reason': reasonRaw.isEmpty ? null : reasonRaw,
        });

        success++;
      } catch (e) {
        fail++;
        errors.add(
          '$studentKey ($dateRaw) : ${UserFriendlyError.format(e, fallback: 'Impossible d\'enregistrer cette absence.')}',
        );
      }
    }

    return BulkImportExecutionResult(
      successCount: success,
      failCount: fail,
      errors: errors,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AdminBulkImportView(
      subtitle:
          'Ajoutez plusieurs absences simultanément depuis un fichier Excel (.xlsx) ou CSV',
      itemSingularLabel: 'absence',
      itemPluralLabel: 'absences',
      onBack: onBack,
      requiredColumns: const [
        BulkImportColumnSpec(
          label: 'Étudiant (Email ou Code)',
          badge: 'REQUIS',
          isRequired: true,
        ),
        BulkImportColumnSpec(
          label: 'Date',
          badge: 'REQUIS',
          isRequired: true,
        ),
        BulkImportColumnSpec(
          label: 'Heures',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
        BulkImportColumnSpec(
          label: 'Matière',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
        BulkImportColumnSpec(
          label: 'Justifié',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
        BulkImportColumnSpec(
          label: 'Motif',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
      ],
      previewColumns: const [
        'Étudiant',
        'Date',
        'Heures',
        'Matière',
        'Justifié',
        'Motif',
      ],
      previewRows: const [
        [
          'ahmed.benali@ecole.tn',
          '15/10/2026',
          '2',
          'Mathématiques',
          'Non',
          '—',
        ],
        [
          'STU-2026-0002',
          '16/10/2026',
          '1',
          'Physique',
          'Oui',
          'Certificat médical',
        ],
      ],
      onDownloadTemplate: _downloadTemplate,
      parseCells: (cells) {
        if (cells.length < 2) return null;
        final student = cells[0].trim();
        final date = cells[1].trim();
        if (student.isEmpty || date.isEmpty) return null;
        if (_BulkTenantHelper.isHeaderValue(
          student,
          const [
            'etudiant (email ou code)',
            'etudiant',
            'email',
            'code etudiant',
          ],
        )) {
          return null;
        }
        return {
          'student': student,
          'date': date,
          'hours': cells.length > 2 ? cells[2].trim() : '2',
          'subject': cells.length > 3 ? cells[3].trim() : '',
          'justified': cells.length > 4 ? cells[4].trim() : 'Non',
          'reason': cells.length > 5 ? cells[5].trim() : '',
        };
      },
      itemTitleBuilder: (item) => item['student'] ?? '',
      itemSubtitleBuilder: (item) {
        final date = item['date'] ?? '';
        final hours = (item['hours']?.isNotEmpty == true) ? item['hours']! : '2';
        return 'Date: $date • ${hours}h';
      },
      itemMetaBuilder: (item) {
        final subj = item['subject'] ?? '';
        final reason = item['reason'] ?? '';
        if (subj.isNotEmpty && reason.isNotEmpty) return '$subj • $reason';
        if (subj.isNotEmpty) return 'Matière: $subj';
        if (reason.isNotEmpty) return 'Motif: $reason';
        return null;
      },
      itemBadgeBuilder: (item) =>
          _parseJustified(item['justified'] ?? '') ? 'Justifiée' : 'Non justifiée',
      itemIconBuilder: (_) => Icons.event_busy_rounded,
      onImport: _importAbsences,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 5. RESULTS (RÉSULTATS / NOTES) BULK IMPORT
// ═══════════════════════════════════════════════════════════════════════════

class ResultsBulkImportView extends StatelessWidget {
  final VoidCallback onBack;
  final String? selectedSemesterId;

  const ResultsBulkImportView({
    super.key,
    required this.onBack,
    this.selectedSemesterId,
  });

  Future<
      ({
        String schoolId,
        String? defaultSemesterId,
        List<Map<String, dynamic>> semesters,
        List<Map<String, dynamic>> enrollments,
        List<Map<String, dynamic>> subjects,
        List<Map<String, dynamic>> offerings,
      })> _loadResultsContext() async {
    final schoolId = await _BulkTenantHelper.resolveSchoolId();
    if (schoolId == null) {
      throw Exception('Impossible de déterminer l\'établissement actuel.');
    }

    final client = Supabase.instance.client;

    // Load current academic year & classes in parallel
    final initParallel = await Future.wait<dynamic>([
      client
          .from('academic_years')
          .select('id, is_current')
          .eq('school_id', schoolId)
          .order('is_current', ascending: false),
      client.from('classes').select('id, name').eq('school_id', schoolId),
      client
          .from('subjects')
          .select('id, code, name, default_coefficient')
          .eq('school_id', schoolId)
          .eq('is_active', true)
          .order('name'),
    ]);

    final years = List<Map<String, dynamic>>.from(initParallel[0] as List);
    final classes = List<Map<String, dynamic>>.from(initParallel[1] as List);
    final subjects = List<Map<String, dynamic>>.from(initParallel[2] as List);

    final currentYearId =
        years.isNotEmpty ? years.first['id']?.toString() : null;
    final classIds = classes.map((c) => c['id'].toString()).toList();
    final classNameById = {
      for (final c in classes) c['id'].toString(): c['name']?.toString() ?? '',
    };

    List<Map<String, dynamic>> semesters = [];
    if (currentYearId != null) {
      final semResp = await client
          .from('semesters')
          .select('id, name, number')
          .eq('academic_year_id', currentYearId)
          .eq('school_id', schoolId)
          .order('number');
      semesters = List<Map<String, dynamic>>.from(semResp as List);
    }

    String? defaultSemId = selectedSemesterId;
    if (defaultSemId == null && semesters.isNotEmpty) {
      defaultSemId = semesters.first['id']?.toString();
    }

    if (classIds.isEmpty) {
      return (
        schoolId: schoolId,
        defaultSemesterId: defaultSemId,
        semesters: semesters,
        enrollments: <Map<String, dynamic>>[],
        subjects: subjects,
        offerings: <Map<String, dynamic>>[],
      );
    }

    final secondParallel = await Future.wait<dynamic>([
      client
          .from('enrollments')
          .select('id, user_id, class_id, student_code, users(id, full_name, email, student_code)')
          .inFilter('class_id', classIds)
          .eq('is_active', true),
      client
          .from('subject_offerings')
          .select('id, class_id, semester_id, subject_id, coefficient, subjects(id, code, name), grade_components(id, name, weight_percent)')
          .inFilter('class_id', classIds),
    ]);

    final enrollments =
        List<Map<String, dynamic>>.from(secondParallel[0] as List);
    for (final e in enrollments) {
      e['class_name'] = classNameById[e['class_id']?.toString() ?? ''] ?? '';
    }

    return (
      schoolId: schoolId,
      defaultSemesterId: defaultSemId,
      semesters: semesters,
      enrollments: enrollments,
      subjects: subjects,
      offerings: List<Map<String, dynamic>>.from(secondParallel[1] as List),
    );
  }

  Future<void> _downloadTemplate() async {
    final studentRows = <List<String>>[];
    final subjectRows = <List<String>>[];
    var exStudent1 = 'ahmed.benali@example.com';
    var exStudent2 = 'STU-2026-0001';
    var exSubject1 = 'Mathématiques';
    var exSubject2 = 'Physique';

    try {
      final ctx = await _loadResultsContext();
      for (final e in ctx.enrollments) {
        final u = e['users'] as Map<String, dynamic>?;
        studentRows.add([
          u?['email']?.toString() ?? '',
          e['student_code']?.toString() ?? u?['student_code']?.toString() ?? '',
          u?['full_name']?.toString() ?? '',
          e['class_name']?.toString() ?? '',
        ]);
      }
      if (studentRows.isNotEmpty) {
        exStudent1 = studentRows.first[0].isNotEmpty
            ? studentRows.first[0]
            : studentRows.first[2];
        if (studentRows.length > 1) {
          exStudent2 = studentRows[1][1].isNotEmpty
              ? studentRows[1][1]
              : (studentRows[1][0].isNotEmpty
                  ? studentRows[1][0]
                  : studentRows[1][2]);
        }
      }
      for (final s in ctx.subjects) {
        subjectRows.add([
          s['code']?.toString() ?? '',
          s['name']?.toString() ?? '',
        ]);
      }
      if (subjectRows.isNotEmpty) {
        exSubject1 = subjectRows.first[1];
        if (subjectRows.length > 1) exSubject2 = subjectRows[1][1];
      }
    } catch (_) {}

    await AdminBulkImportView.saveExcelWorkbook(
      fileName: 'modele_import_resultats.xlsx',
      primarySheet: BulkImportSheetData(
        name: 'Résultats',
        headers: const [
          'Étudiant (Email ou Code) *',
          'Matière *',
          'Note *',
          'Épreuve',
          'Semestre',
        ],
        rows: [
          [exStudent1, exSubject1, '15.5', 'DS', '1'],
          [exStudent2, exSubject2, '14', 'DC', '1'],
        ],
      ),
      referenceSheets: [
        if (studentRows.isNotEmpty)
          BulkImportSheetData(
            name: 'Étudiants',
            headers: const ['Email', 'Code Étudiant', 'Nom complet', 'Classe'],
            rows: studentRows,
          ),
        if (subjectRows.isNotEmpty)
          BulkImportSheetData(
            name: 'Matières',
            headers: const ['Code Matière', 'Nom de la Matière'],
            rows: subjectRows,
          ),
      ],
    );
  }

  ({double? value, String status}) _parseGradeValue(String raw) {
    final upper = raw.trim().toUpperCase();
    if (upper == 'ABS' || upper == 'ABSENT') {
      return (value: null, status: 'ABS');
    }
    if (upper == 'DISP' || upper == 'DISPENSE' || upper == 'DISPENSÉ') {
      return (value: null, status: 'DISP');
    }
    final parsed = double.tryParse(upper.replaceAll(',', '.'));
    if (parsed == null || parsed < 0 || parsed > 20) {
      throw Exception(
        'Note invalide "$raw" (doit être comprise entre 0 et 20, ou ABS / DISP).',
      );
    }
    return (value: parsed, status: 'OK');
  }

  Future<BulkImportExecutionResult> _importResults(
    List<Map<String, String>> items,
    void Function(String) onStatus,
  ) async {
    onStatus('Chargement des inscriptions, matières et semestres...');
    final ctx = await _loadResultsContext();
    final client = Supabase.instance.client;
    final repo = ResultsRepository(client);

    final enrollmentLookup = <String, Map<String, dynamic>>{};
    for (final e in ctx.enrollments) {
      final u = e['users'] as Map<String, dynamic>?;
      final email = _BulkTenantHelper.normalize(u?['email']?.toString() ?? '');
      final code1 =
          _BulkTenantHelper.normalize(e['student_code']?.toString() ?? '');
      final code2 =
          _BulkTenantHelper.normalize(u?['student_code']?.toString() ?? '');
      final name =
          _BulkTenantHelper.normalize(u?['full_name']?.toString() ?? '');
      if (email.isNotEmpty) enrollmentLookup[email] = e;
      if (code1.isNotEmpty) enrollmentLookup[code1] = e;
      if (code2.isNotEmpty) enrollmentLookup[code2] = e;
      if (name.isNotEmpty) enrollmentLookup.putIfAbsent(name, () => e);
    }

    final subjectLookup = <String, Map<String, dynamic>>{};
    for (final s in ctx.subjects) {
      final code = _BulkTenantHelper.normalize(s['code']?.toString() ?? '');
      final name = _BulkTenantHelper.normalize(s['name']?.toString() ?? '');
      if (code.isNotEmpty) subjectLookup[code] = s;
      if (name.isNotEmpty) subjectLookup[name] = s;
    }

    final semesterLookup = <String, String>{};
    for (final sem in ctx.semesters) {
      final id = sem['id']?.toString() ?? '';
      final numStr = sem['number']?.toString() ?? '';
      final name = _BulkTenantHelper.normalize(sem['name']?.toString() ?? '');
      if (id.isNotEmpty) {
        if (numStr.isNotEmpty) {
          semesterLookup[numStr] = id;
          semesterLookup['s$numStr'] = id;
          semesterLookup['semestre $numStr'] = id;
        }
        if (name.isNotEmpty) semesterLookup[name] = id;
      }
    }

    // Cache offerings by "$classId|$semesterId|$subjectId"
    final offeringCache = <String, Map<String, dynamic>>{};
    for (final o in ctx.offerings) {
      final cid = o['class_id']?.toString() ?? '';
      final semId = o['semester_id']?.toString() ?? '';
      final subId = o['subject_id']?.toString() ?? '';
      if (cid.isNotEmpty && semId.isNotEmpty && subId.isNotEmpty) {
        offeringCache['$cid|$semId|$subId'] = Map<String, dynamic>.from(o);
      }
    }

    var success = 0;
    var fail = 0;
    final errors = <String>[];

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final studentKey = item['student']?.trim() ?? '';
      final subjectKey = item['subject']?.trim() ?? '';
      final gradeRaw = item['grade']?.trim() ?? '';
      final componentRaw = item['component']?.trim() ?? '';
      final semesterRaw = item['semester']?.trim() ?? '';

      onStatus(
        'Importation ${i + 1}/${items.length} : $studentKey ($subjectKey)...',
      );

      try {
        final enrollment =
            enrollmentLookup[_BulkTenantHelper.normalize(studentKey)];
        if (enrollment == null) {
          throw Exception('Étudiant inscrit introuvable pour "$studentKey".');
        }

        final subject = subjectLookup[_BulkTenantHelper.normalize(subjectKey)];
        if (subject == null) {
          throw Exception('Matière introuvable : "$subjectKey".');
        }

        String? semesterId = ctx.defaultSemesterId;
        if (semesterRaw.isNotEmpty) {
          final resolved =
              semesterLookup[_BulkTenantHelper.normalize(semesterRaw)];
          if (resolved == null) {
            throw Exception('Semestre introuvable : "$semesterRaw".');
          }
          semesterId = resolved;
        }
        if (semesterId == null) {
          throw Exception('Aucun semestre actif trouvé.');
        }

        final parsedGrade = _parseGradeValue(gradeRaw);

        final classId = enrollment['class_id'].toString();
        final subjectId = subject['id'].toString();
        final cacheKey = '$classId|$semesterId|$subjectId';

        var offering = offeringCache[cacheKey];
        if (offering == null) {
          final coef =
              (subject['default_coefficient'] as num?)?.toDouble() ?? 1.0;
          final createdOffering = await client
              .from('subject_offerings')
              .insert({
                'school_id': ctx.schoolId,
                'class_id': classId,
                'semester_id': semesterId,
                'subject_id': subjectId,
                'coefficient': coef,
                'is_active': true,
              })
              .select('id, class_id, semester_id, subject_id, coefficient')
              .single();
          offering = {
            ...Map<String, dynamic>.from(createdOffering),
            'grade_components': <Map<String, dynamic>>[],
          };
          offeringCache[cacheKey] = offering;
        }

        final offeringId = offering['id'].toString();
        var components = List<Map<String, dynamic>>.from(
          (offering['grade_components'] as List?) ?? const [],
        );

        String componentId;
        if (components.isEmpty) {
          final compName = componentRaw.isNotEmpty ? componentRaw : 'Examen';
          final createdComp = await client
              .from('grade_components')
              .insert({
                'subject_offering_id': offeringId,
                'name': compName,
                'weight_percent': 100,
              })
              .select('id, name, weight_percent')
              .single();
          final compMap = Map<String, dynamic>.from(createdComp);
          components = [compMap];
          offering['grade_components'] = components;
          componentId = compMap['id'].toString();
        } else if (componentRaw.isNotEmpty) {
          final targetNorm = _BulkTenantHelper.normalize(componentRaw);
          Map<String, dynamic>? matched;
          for (final c in components) {
            if (_BulkTenantHelper.normalize(c['name']?.toString() ?? '') ==
                targetNorm) {
              matched = c;
              break;
            }
          }
          if (matched == null) {
            throw Exception(
              'Épreuve "$componentRaw" introuvable pour $subjectKey (disponibles : ${components.map((c) => c['name']).join(', ')}).',
            );
          }
          componentId = matched['id'].toString();
        } else {
          // Pick component with highest weight_percent (e.g. DS / Examen)
          components.sort((a, b) {
            final wa = (a['weight_percent'] as num?)?.toDouble() ?? 0;
            final wb = (b['weight_percent'] as num?)?.toDouble() ?? 0;
            return wb.compareTo(wa);
          });
          componentId = components.first['id'].toString();
        }

        await repo.saveGrade(
          enrollmentId: enrollment['id'].toString(),
          studentId: enrollment['user_id'].toString(),
          subjectOfferingId: offeringId,
          componentId: componentId,
          value: parsedGrade.value,
          status: parsedGrade.status,
        );

        success++;
      } catch (e) {
        fail++;
        errors.add(
          '$studentKey ($subjectKey) : ${UserFriendlyError.format(e, fallback: 'Impossible d\'enregistrer cette note.')}',
        );
      }
    }

    return BulkImportExecutionResult(
      successCount: success,
      failCount: fail,
      errors: errors,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AdminBulkImportView(
      subtitle:
          'Importez plusieurs notes et résultats simultanément depuis un fichier Excel (.xlsx) ou CSV',
      itemSingularLabel: 'note',
      itemPluralLabel: 'notes',
      onBack: onBack,
      requiredColumns: const [
        BulkImportColumnSpec(
          label: 'Étudiant (Email ou Code)',
          badge: 'REQUIS',
          isRequired: true,
        ),
        BulkImportColumnSpec(
          label: 'Matière',
          badge: 'REQUIS',
          isRequired: true,
        ),
        BulkImportColumnSpec(
          label: 'Note',
          badge: 'REQUIS',
          isRequired: true,
        ),
        BulkImportColumnSpec(
          label: 'Épreuve',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
        BulkImportColumnSpec(
          label: 'Semestre',
          badge: 'OPTIONNEL',
          isRequired: false,
        ),
      ],
      previewColumns: const [
        'Étudiant',
        'Matière',
        'Note',
        'Épreuve',
        'Semestre',
      ],
      previewRows: const [
        ['ahmed.benali@ecole.tn', 'Mathématiques', '15.5', 'DS', '1'],
        ['STU-2026-0002', 'Sciences Physiques', '14.0', 'DC', '1'],
      ],
      onDownloadTemplate: _downloadTemplate,
      parseCells: (cells) {
        if (cells.length < 3) return null;
        final student = cells[0].trim();
        final subject = cells[1].trim();
        final grade = cells[2].trim();
        if (student.isEmpty || subject.isEmpty || grade.isEmpty) return null;
        if (_BulkTenantHelper.isHeaderValue(
          student,
          const [
            'etudiant (email ou code)',
            'etudiant',
            'email',
            'code etudiant',
          ],
        )) {
          return null;
        }
        return {
          'student': student,
          'subject': subject,
          'grade': grade,
          'component': cells.length > 3 ? cells[3].trim() : '',
          'semester': cells.length > 4 ? cells[4].trim() : '',
        };
      },
      itemTitleBuilder: (item) => item['student'] ?? '',
      itemSubtitleBuilder: (item) {
        final subject = item['subject'] ?? '';
        final comp = item['component'] ?? '';
        return comp.isNotEmpty ? '$subject ($comp)' : subject;
      },
      itemMetaBuilder: (item) {
        final sem = item['semester'] ?? '';
        return sem.isNotEmpty ? 'Semestre $sem' : null;
      },
      itemBadgeBuilder: (item) {
        final g = item['grade'] ?? '';
        final upper = g.toUpperCase();
        if (upper == 'ABS' || upper == 'DISP') return upper;
        return '$g / 20';
      },
      itemIconBuilder: (_) => Icons.assessment_outlined,
      onImport: _importResults,
    );
  }
}
