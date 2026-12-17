import 'package:excel/excel.dart' hide Border, TextSpan, BorderStyle;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/services/web_export_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/csv_helper.dart';
import '../../core/utils/error_messages.dart';
import 'ios_loader.dart';

/// Column badge metadata displayed in Step 2 ("Colonnes requises").
class BulkImportColumnSpec {
  final String label;
  final String badge;
  final bool isRequired;

  const BulkImportColumnSpec({
    required this.label,
    required this.badge,
    required this.isRequired,
  });
}

/// Optional reference sheet appended to the downloaded `.xlsx` template.
class BulkImportSheetData {
  final String name;
  final List<String> headers;
  final List<List<String>> rows;

  const BulkImportSheetData({
    required this.name,
    required this.headers,
    required this.rows,
  });
}

/// Result returned after executing a batch import.
class BulkImportExecutionResult {
  final int successCount;
  final int failCount;
  final List<String> errors;
  final List<Map<String, String>> createdCredentials;

  const BulkImportExecutionResult({
    required this.successCount,
    required this.failCount,
    this.errors = const [],
    this.createdCredentials = const [],
  });
}

/// Reusable inline Bulk Import view matching the Users UI kit.
///
/// Pure Flutter (no `dart:html` or `AdminSidebar` import) so it runs cleanly in
/// both Flutter Web/Desktop builds and VM widget tests.
class AdminBulkImportView extends StatefulWidget {
  final String title;
  final String subtitle;
  final String itemSingularLabel;
  final String itemPluralLabel;
  final VoidCallback onBack;
  final List<BulkImportColumnSpec> requiredColumns;
  final List<String> previewColumns;
  final List<List<String>> previewRows;
  final Future<void> Function() onDownloadTemplate;
  final Future<void> Function()? onDownloadCsvTemplate;
  final Map<String, String>? Function(List<String> cells) parseCells;
  final List<Map<String, String>> Function(List<List<String>> rows)? parseTable;
  final String Function(Map<String, String> item) itemTitleBuilder;
  final String Function(Map<String, String> item) itemSubtitleBuilder;
  final String? Function(Map<String, String> item)? itemMetaBuilder;
  final String Function(Map<String, String> item)? itemBadgeBuilder;
  final IconData Function(Map<String, String> item)? itemIconBuilder;
  final Future<BulkImportExecutionResult> Function(
    List<Map<String, String>> items,
    void Function(String status) onStatus,
  ) onImport;
  final bool showCredentialsSection;
  final String credentialsExportPrefix;
  final String credentialsExtraHeader;

  const AdminBulkImportView({
    super.key,
    this.title = 'Importation en Masse',
    required this.subtitle,
    required this.itemSingularLabel,
    required this.itemPluralLabel,
    required this.onBack,
    required this.requiredColumns,
    required this.previewColumns,
    required this.previewRows,
    required this.onDownloadTemplate,
    this.onDownloadCsvTemplate,
    required this.parseCells,
    this.parseTable,
    required this.itemTitleBuilder,
    required this.itemSubtitleBuilder,
    this.itemMetaBuilder,
    this.itemBadgeBuilder,
    this.itemIconBuilder,
    required this.onImport,
    this.showCredentialsSection = false,
    this.credentialsExportPrefix = 'identifiants_generes',
    this.credentialsExtraHeader = 'Détails',
  });

  /// Helper to build and save an `.xlsx` workbook via Web download or `FilePicker`.
  static Future<void> saveExcelWorkbook({
    required String fileName,
    required BulkImportSheetData primarySheet,
    List<BulkImportSheetData> referenceSheets = const [],
  }) async {
    final excel = Excel.createExcel();

    void populateSheet(BulkImportSheetData spec) {
      final sheet = excel[spec.name];
      for (var col = 0; col < spec.headers.length; col++) {
        sheet
            .cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: 0))
            .value = TextCellValue(spec.headers[col]);
      }
      for (var rowIdx = 0; rowIdx < spec.rows.length; rowIdx++) {
        final row = spec.rows[rowIdx];
        for (var col = 0; col < row.length; col++) {
          sheet
              .cell(
                CellIndex.indexByColumnRow(
                  columnIndex: col,
                  rowIndex: rowIdx + 1,
                ),
              )
              .value = TextCellValue(row[col]);
        }
      }
    }

    populateSheet(primarySheet);
    for (final refSheet in referenceSheets) {
      if (refSheet.rows.isNotEmpty) {
        populateSheet(refSheet);
      }
    }

    if (primarySheet.name != 'Sheet1' && excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }

    final bytes = excel.encode();
    if (bytes != null) {
      final raw = Uint8List.fromList(bytes);
      if (kIsWeb) {
        downloadBytesAsFile(
          raw,
          fileName,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        );
      } else {
        await FilePicker.platform.saveFile(
          dialogTitle: 'Enregistrer le modèle',
          fileName: fileName,
          type: FileType.custom,
          allowedExtensions: const ['xlsx'],
          bytes: raw,
        );
      }
    }
  }

  /// Helper to build and save a UTF-8 BOM `.csv` template (`;` delimited for Excel).
  static Future<void> saveCsvTemplate({
    required String fileName,
    required List<String> headers,
    required List<List<String>> rows,
    String separator = ';',
  }) async {
    final raw = CsvHelper.encodeCsvWithBom(
      [headers, ...rows],
      separator: separator,
    );
    if (kIsWeb) {
      downloadBytesAsFile(raw, fileName, 'text/csv;charset=utf-8');
    } else {
      await FilePicker.platform.saveFile(
        dialogTitle: 'Enregistrer le modèle CSV',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: const ['csv'],
        bytes: raw,
      );
    }
  }

  /// Splits a CSV line supporting quoted fields and `;` or `,` delimiters.
  static List<String> splitCsvLine(String line) {
    final records = CsvHelper.parseRecords(line);
    return records.isEmpty ? const [] : records.first;
  }

  @override
  State<AdminBulkImportView> createState() => _AdminBulkImportViewState();
}

class _AdminBulkImportViewState extends State<AdminBulkImportView> {
  List<Map<String, String>> _parsedItems = [];
  List<Map<String, String>> _createdCredentials = [];
  List<String> _errors = [];
  bool _isLoading = false;
  bool _isImporting = false;
  String _status = '';
  int _successCount = 0;
  int _failCount = 0;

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
          onTap: widget.onBack,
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
                Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111827),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.subtitle,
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
    return Container(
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
                            Expanded(
                              child: _buildStep3Card(stretchHeight: true),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  if (_status.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    _buildStatusCard(),
                  ],
                  if (_parsedItems.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    _buildParsedPreviewSection(),
                  ],
                  if (widget.showCredentialsSection &&
                      _createdCredentials.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    _buildCreatedCredentialsSection(),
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
  }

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
                  onPressed: () async {
                    try {
                      await widget.onDownloadTemplate();
                    } catch (e) {
                      if (!mounted) return;
                      setState(() {
                        _status = UserFriendlyError.format(
                          e,
                          fallback: 'Erreur lors du téléchargement du modèle.',
                        );
                      });
                    }
                  },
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
              if (widget.onDownloadCsvTemplate != null)
                SizedBox(
                  height: 40,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        await widget.onDownloadCsvTemplate!();
                      } catch (e) {
                        if (!mounted) return;
                        setState(() {
                          _status = UserFriendlyError.format(
                            e,
                            fallback: 'Erreur lors du téléchargement du modèle CSV.',
                          );
                        });
                      }
                    },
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
                      'Votre fichier doit contenir exactement ces en-têtes de colonnes :',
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
          for (var i = 0; i < widget.requiredColumns.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _buildColumnRow(
              widget.requiredColumns[i].label,
              widget.requiredColumns[i].badge,
              widget.requiredColumns[i].isRequired,
            ),
          ],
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

  Widget _buildStep3Card({bool stretchHeight = false}) {
    final countLabel = _parsedItems.length > 1
        ? '${_parsedItems.length} ${widget.itemPluralLabel} prêt(s)'
        : '${_parsedItems.length} ${widget.itemSingularLabel} prêt(e)';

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
            painter: _BulkDashedBorderPainter(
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
                        _parsedItems.isNotEmpty
                            ? countLabel
                            : 'Aucun fichier sélectionné',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: _parsedItems.isNotEmpty
                              ? const Color(0xFF111827)
                              : const Color(0xFF64748B),
                        ),
                      ),
                      if (_parsedItems.isEmpty)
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
                        (_isImporting || _parsedItems.isEmpty) ? null : _runImport,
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
                      elevation: _parsedItems.isEmpty ? 0 : 2,
                    ),
                    child: Text(
                      _isImporting
                          ? 'Import en cours...'
                          : 'Démarrer l\'importation',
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
                headingRowColor:
                    WidgetStateProperty.all(const Color(0xFFF8FAFC)),
                headingRowHeight: 44,
                dataRowMinHeight: 46,
                dataRowMaxHeight: 46,
                columns: [
                  for (final col in widget.previewColumns)
                    DataColumn(
                      label: Text(
                        col.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                ],
                rows: [
                  for (final row in widget.previewRows)
                    DataRow(
                      cells: [
                        for (var idx = 0; idx < widget.previewColumns.length; idx++)
                          DataCell(
                            Text(
                              idx < row.length ? row[idx] : '',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight:
                                    idx == 0 ? FontWeight.w500 : FontWeight.w400,
                                color: idx == 0
                                    ? const Color(0xFF111827)
                                    : const Color(0xFF64748B),
                              ),
                            ),
                          ),
                      ],
                    ),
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

    final lower = _status.toLowerCase();
    if (lower.contains('erreur') || lower.contains('échec') && _successCount == 0) {
      bgColor = AppColors.errorSoft;
      textColor = AppColors.error;
      icon = Icons.error;
    } else if (lower.contains('succès') || lower.contains('terminé')) {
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

  Widget _buildParsedPreviewSection() {
    final label = _parsedItems.length > 1
        ? widget.itemPluralLabel
        : widget.itemSingularLabel;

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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_parsedItems.length} $label trouvé(s)',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Cliquez sur × pour retirer une ligne avant l\'import',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                children: [
                  if (_parsedItems.length > 1)
                    TextButton.icon(
                      onPressed: _isImporting
                          ? null
                          : () {
                              setState(() {
                                _parsedItems.clear();
                                _status = 'Liste vidée';
                              });
                            },
                      icon: const Icon(Icons.clear_all, size: 18),
                      label: const Text('Tout supprimer'),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.error,
                      ),
                    ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed:
                        _isImporting || _parsedItems.isEmpty ? null : _runImport,
                    icon: _isImporting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: IosLoader.small(
                              color: AppColors.textOnPrimary,
                            ),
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
              itemCount: _parsedItems.length,
              separatorBuilder: (_, __) =>
                  const Divider(height: 1, color: AppColors.slate200),
              itemBuilder: (context, index) {
                final item = _parsedItems[index];
                final meta = widget.itemMetaBuilder?.call(item);
                final badge = widget.itemBadgeBuilder?.call(item);
                final icon =
                    widget.itemIconBuilder?.call(item) ?? Icons.article_outlined;

                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: const Color(0xFFF5F3FF),
                    child: Icon(
                      icon,
                      color: const Color(0xFF655DD5),
                      size: 18,
                    ),
                  ),
                  title: Text(
                    widget.itemTitleBuilder(item),
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.itemSubtitleBuilder(item)),
                      if (meta != null && meta.isNotEmpty)
                        Text(
                          meta,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.success,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                    ],
                  ),
                  isThreeLine: meta != null && meta.isNotEmpty,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (badge != null && badge.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF5F3FF),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            badge,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF655DD5),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      IconButton(
                        icon: const Icon(
                          Icons.close,
                          color: AppColors.error,
                          size: 20,
                        ),
                        tooltip: 'Supprimer de la liste',
                        onPressed: _isImporting
                            ? null
                            : () {
                                setState(() {
                                  _parsedItems.removeAt(index);
                                  _status =
                                      '${_parsedItems.length} ${widget.itemPluralLabel} restant(s)';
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

  Widget _buildCreatedCredentialsSection() {
    return Container(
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
              const Icon(Icons.check_circle, color: AppColors.success),
              const SizedBox(width: 12),
              Text(
                '$_successCount ${widget.itemPluralLabel} créé(s) avec succès',
                style: const TextStyle(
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
            child: const Row(
              children: [
                Icon(Icons.warning_amber, color: AppColors.warning),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'IMPORTANT : Copiez ou téléchargez les identifiants ci-dessous. Les mots de passe ne seront plus accessibles après fermeture.',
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
              itemCount: _createdCredentials.length,
              separatorBuilder: (_, __) =>
                  const Divider(height: 1, color: AppColors.slate200),
              itemBuilder: (context, index) {
                final user = _createdCredentials[index];
                return ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: AppColors.successSoft,
                    child: Icon(Icons.check, color: AppColors.success),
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
                          style: const TextStyle(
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
                              content: Text('Mot de passe copié !'),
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
              const Icon(Icons.error, color: AppColors.error),
              const SizedBox(width: 12),
              Text(
                '$_failCount erreur(s)',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AppColors.error,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: _errors.length,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  '• ${_errors[index]}',
                  style: const TextStyle(color: AppColors.error, fontSize: 13),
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
        _parsedItems = [];
        _createdCredentials = [];
        _errors = [];
      });

      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['xlsx', 'xls', 'csv'],
        withData: true,
      );

      if (result != null && result.files.single.bytes != null) {
        final bytes = result.files.single.bytes!;
        final fileName = result.files.single.name.toLowerCase();
        final items = <Map<String, String>>[];

        if (fileName.endsWith('.csv')) {
          final rows = CsvHelper.parseCsvBytes(bytes);
          if (widget.parseTable != null) {
            items.addAll(widget.parseTable!(rows));
          } else {
            for (var i = 1; i < rows.length; i++) {
              final cells = rows[i];
              if (cells.every((c) => c.isEmpty)) continue;
              final parsed = widget.parseCells(cells);
              if (parsed != null) items.add(parsed);
            }
          }
        } else {
          final excel = Excel.decodeBytes(bytes);
          for (final table in excel.tables.keys) {
            final sheet = excel.tables[table]!;
            final rows = <List<String>>[];
            for (var i = 0; i < sheet.maxRows; i++) {
              final row = sheet.rows[i];
              if (row.isEmpty) continue;
              final cells = row
                  .map((cell) => cell?.value?.toString().trim() ?? '')
                  .toList();
              if (cells.every((c) => c.isEmpty)) continue;
              rows.add(cells);
            }
            if (widget.parseTable != null) {
              items.addAll(widget.parseTable!(rows));
            } else {
              for (var i = 1; i < rows.length; i++) {
                final parsed = widget.parseCells(rows[i]);
                if (parsed != null) items.add(parsed);
              }
            }
            break;
          }
        }

        if (!mounted) return;
        setState(() {
          _parsedItems = items;
          _status = items.isEmpty
              ? 'Aucune donnée valide trouvée dans le fichier'
              : '${items.length} ${items.length > 1 ? widget.itemPluralLabel : widget.itemSingularLabel} prêt(s) à importer';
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
              'Impossible de lire le fichier sélectionné. Vérifiez son format et réessayez.',
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _runImport() async {
    if (_parsedItems.isEmpty || _isImporting) return;

    setState(() {
      _isImporting = true;
      _status = 'Démarrage de l\'importation...';
      _errors = [];
      _createdCredentials = [];
      _successCount = 0;
      _failCount = 0;
    });

    try {
      final result = await widget.onImport(
        List<Map<String, String>>.from(_parsedItems),
        (progressStatus) {
          if (!mounted) return;
          setState(() => _status = progressStatus);
        },
      );

      if (!mounted) return;
      setState(() {
        _isImporting = false;
        _parsedItems = [];
        _successCount = result.successCount;
        _failCount = result.failCount;
        _errors = result.errors;
        _createdCredentials = result.createdCredentials;
        _status =
            'Import terminé : ${result.successCount} succès, ${result.failCount} échec(s)';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isImporting = false;
        _status = 'Erreur lors de l\'import : ${UserFriendlyError.format(e)}';
      });
    }
  }

  Future<void> _exportCredentials() async {
    if (_createdCredentials.isEmpty) return;

    final timestamp = DateTime.now()
        .toString()
        .split('.')
        .first
        .replaceAll(':', '-')
        .replaceAll(' ', '_');

    await AdminBulkImportView.saveExcelWorkbook(
      fileName: '${widget.credentialsExportPrefix}_$timestamp.xlsx',
      primarySheet: BulkImportSheetData(
        name: 'Identifiants',
        headers: [
          'Nom complet',
          'Email',
          'Mot de passe',
          widget.credentialsExtraHeader,
        ],
        rows: _createdCredentials
            .map(
              (c) => [
                c['fullName'] ?? '',
                c['email'] ?? '',
                c['password'] ?? '',
                c['extra'] ?? '',
              ],
            )
            .toList(),
      ),
    );
  }
}

class _BulkDashedBorderPainter extends CustomPainter {
  final Color color;

  const _BulkDashedBorderPainter({required this.color});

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
    for (final metric in path.computeMetrics()) {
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
