import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../data/services/user_management_service.dart';
import '../../data/services/school_data_seeder.dart';

final platformProvider =
    NotifierProvider<PlatformNotifier, PlatformState>(PlatformNotifier.new);

class PlatformState {
  final bool isLoading;
  final String? errorMessage;
  final List<Map<String, dynamic>> schools;
  final List<Map<String, dynamic>> plans;
  final List<Map<String, dynamic>> invoices;
  final List<Map<String, dynamic>> pendingPayments;
  final List<Map<String, dynamic>> recentAiLogs;
  final List<Map<String, dynamic>> auditLogs;
  final List<Map<String, dynamic>> bugReports;
  final List<Map<String, dynamic>> securityEvents;
  final Map<String, dynamic>? sloMetrics;
  final Map<String, dynamic>? platformSettings;
  final Map<String, dynamic> kpis;

  PlatformState({
    this.isLoading = false,
    this.errorMessage,
    this.schools = const [],
    this.plans = const [],
    this.invoices = const [],
    this.pendingPayments = const [],
    this.recentAiLogs = const [],
    this.auditLogs = const [],
    this.bugReports = const [],
    this.securityEvents = const [],
    this.sloMetrics,
    this.platformSettings,
    this.kpis = const {},
  });

  PlatformState copyWith({
    bool? isLoading,
    String? errorMessage,
    List<Map<String, dynamic>>? schools,
    List<Map<String, dynamic>>? plans,
    List<Map<String, dynamic>>? invoices,
    List<Map<String, dynamic>>? pendingPayments,
    List<Map<String, dynamic>>? recentAiLogs,
    List<Map<String, dynamic>>? auditLogs,
    List<Map<String, dynamic>>? bugReports,
    List<Map<String, dynamic>>? securityEvents,
    Map<String, dynamic>? sloMetrics,
    Map<String, dynamic>? platformSettings,
    Map<String, dynamic>? kpis,
  }) {
    return PlatformState(
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
      schools: schools ?? this.schools,
      plans: plans ?? this.plans,
      invoices: invoices ?? this.invoices,
      pendingPayments: pendingPayments ?? this.pendingPayments,
      recentAiLogs: recentAiLogs ?? this.recentAiLogs,
      auditLogs: auditLogs ?? this.auditLogs,
      bugReports: bugReports ?? this.bugReports,
      securityEvents: securityEvents ?? this.securityEvents,
      sloMetrics: sloMetrics ?? this.sloMetrics,
      platformSettings: platformSettings ?? this.platformSettings,
      kpis: kpis ?? this.kpis,
    );
  }
}

Map<String, dynamic>? _extractMap(dynamic value) {
  if (value == null) return null;
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  if (value is List && value.isNotEmpty) {
    final first = value.first;
    if (first is Map<String, dynamic>) return first;
    if (first is Map) return Map<String, dynamic>.from(first);
  }
  return null;
}

class PlatformNotifier extends Notifier<PlatformState> {
  @visibleForTesting
  SupabaseClient? testSupabaseClient;

  SupabaseClient get _supabase => testSupabaseClient ?? Supabase.instance.client;
  PlatformState _currentState = PlatformState();
  RealtimeChannel? _bugReportsChannel;
  Timer? _bugRefreshDebounce;
  bool _isRefreshingBugs = false;

  PlatformState get _safeState {
    try {
      return state;
    } catch (_) {
      return _currentState;
    }
  }

  @override
  PlatformState build() {
    _currentState = PlatformState(isLoading: true);
    ref.onDispose(() {
      _bugRefreshDebounce?.cancel();
      final channel = _bugReportsChannel;
      if (channel != null) {
        try {
          _supabase.removeChannel(channel);
        } catch (_) {}
      }
    });
    Future.microtask(() {
      loadAll();
      _subscribeToBugReportsRealtime();
    });
    return _currentState;
  }

  void _subscribeToBugReportsRealtime() {
    if (_bugReportsChannel != null) return;
    try {
      final channel = _supabase.channel('platform_console_bugs_realtime');
      channel
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'bug_reports',
            callback: (_) => _scheduleBugReportsRefresh(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'suggestions',
            callback: (_) => _scheduleBugReportsRefresh(),
          )
          .subscribe();
      _bugReportsChannel = channel;
    } catch (e) {
      debugPrint('PlatformNotifier realtime setup note: $e');
    }
  }

  void _scheduleBugReportsRefresh() {
    _bugRefreshDebounce?.cancel();
    _bugRefreshDebounce = Timer(const Duration(milliseconds: 350), () {
      refreshBugReports();
    });
  }

  void clearError() {
    _currentState = _currentState.copyWith(errorMessage: null);
    try {
      state = _currentState;
    } catch (_) {}
  }

  Future<void> loadAll() async {
    final currentUser = _supabase.auth.currentUser;
    if (currentUser == null) {
      debugPrint('PlatformNotifier.loadAll: No authenticated user session, aborting fetch.');
      _currentState = _currentState.copyWith(
        isLoading: false,
        schools: [],
        plans: [],
        invoices: [],
        pendingPayments: [],
        recentAiLogs: [],
        auditLogs: [],
        bugReports: [],
        kpis: {
          'totalSchools': 0,
          'activeSchools': 0,
          'mrrTnd': 0.0,
          'aiSpendUsd': 0.0,
          'aiTokensMonth': 0,
          'pendingCount': 0,
          'bugReportsCount': 0,
          'openBugsCount': 0,
        },
      );
      try {
        state = _currentState;
      } catch (_) {}
      return;
    }

    _currentState = _currentState.copyWith(isLoading: true, errorMessage: null);
    try {
      state = _currentState;
    } catch (_) {}

    try {
      // 1. Settings
      Map<String, dynamic>? settings;
      try {
        settings = await _supabase
            .from('platform_settings')
            .select()
            .eq('id', 1)
            .maybeSingle();
      } catch (e) {
        debugPrint('PlatformNotifier.loadAll: settings error: $e');
      }

      // 2. Plans
      List<Map<String, dynamic>> plans = [];
      try {
        final plansResp = await _supabase
            .from('subscription_plans')
            .select()
            .order('price_tnd_monthly');
        plans = List<Map<String, dynamic>>.from(plansResp);
      } catch (e) {
        debugPrint('PlatformNotifier.loadAll: plans error: $e');
      }

      // 3. Schools
      List<Map<String, dynamic>> schools = [];
      try {
        final schoolsResp = await _supabase.from('schools').select('''
          id, name, code, logo_url, email, phone, address, is_active, created_at,
          school_subscriptions (
            id, status, billing_cycle, current_period_start, current_period_end,
            plan:subscription_plans(id, code, name, price_tnd_monthly, price_tnd_yearly)
          ),
          ai_school_quotas (
            monthly_budget_usd, spent_current_month_usd, tokens_current_month, is_quota_exceeded, kill_switch_enabled
          )
        ''').order('created_at', ascending: false);
        schools = List<Map<String, dynamic>>.from(schoolsResp);
        debugPrint('PlatformNotifier.loadAll: successfully fetched ${schools.length} schools.');
      } catch (e) {
        debugPrint('PlatformNotifier.loadAll: primary schools query error: $e');
        try {
          final fallbackSchools = await _supabase
              .from('schools')
              .select('id, name, code, logo_url, email, phone, address, is_active, created_at')
              .order('created_at', ascending: false);
          schools = List<Map<String, dynamic>>.from(fallbackSchools);
          debugPrint('PlatformNotifier.loadAll: fallback schools query fetched ${schools.length} schools.');
        } catch (e2) {
          debugPrint('PlatformNotifier.loadAll: fallback schools query error: $e2');
          schools = [];
        }
      }

      // Attach each school's real director/owner login email so table displays do
      // not fall back to the school's generic contact email when a director exists.
      if (schools.isNotEmpty) {
        try {
          final schoolIds = schools
              .map((s) => s['id']?.toString())
              .whereType<String>()
              .where((id) => id.isNotEmpty)
              .toList();
          if (schoolIds.isNotEmpty) {
            final dirRows = await _supabase
                .from('users')
                .select('id, school_id, full_name, email, role, created_at')
                .inFilter('school_id', schoolIds)
                .inFilter('role', ['owner', 'admin', 'staff'])
                .order('created_at', ascending: true);
            final bySchool = <String, List<Map<String, dynamic>>>{};
            for (final row in dirRows) {
              final sid = row['school_id']?.toString();
              if (sid != null && sid.isNotEmpty) {
                bySchool
                    .putIfAbsent(sid, () => [])
                    .add(Map<String, dynamic>.from(row));
              }
            }
            schools = schools.map((s) {
              final sid = s['id']?.toString();
              final candidates = sid != null
                  ? (bySchool[sid] ?? const <Map<String, dynamic>>[])
                  : const <Map<String, dynamic>>[];
              final primary =
                  UserManagementService.pickPrimaryDirectorUser(candidates);
              if (primary == null) return s;
              return {
                ...s,
                'director_email': primary['email'],
                'director_name': primary['full_name'],
                'director_user_id': primary['id'],
              };
            }).toList();
          }
        } catch (dirErr) {
          debugPrint(
            'PlatformNotifier.loadAll: director email enrichment error: $dirErr',
          );
        }
      }

      // 4. Invoices & Payments
      List<Map<String, dynamic>> invoices = [];
      try {
        final invoicesResp = await _supabase.from('invoices').select('''
          id, invoice_number, school_id, amount, currency, status, issue_date, due_date, notes,
          school:schools(id, name, code)
        ''').order('issue_date', ascending: false);
        invoices = List<Map<String, dynamic>>.from(invoicesResp);
      } catch (e) {
        debugPrint('PlatformNotifier.loadAll: invoices error: $e');
      }

      List<Map<String, dynamic>> pendingPayments = [];
      try {
        final paymentsResp = await _supabase.from('invoice_payments').select('''
          id, invoice_id, amount, payment_method, transaction_ref, is_verified, receipt_url, notes, created_at,
          invoice:invoices(id, invoice_number, amount, school:schools(id, name, code))
        ''').eq('is_verified', false).order('created_at', ascending: false);
        pendingPayments = List<Map<String, dynamic>>.from(paymentsResp);
      } catch (e) {
        debugPrint('PlatformNotifier.loadAll: pendingPayments error: $e');
      }

      // 5. AI Telemetry Logs
      List<Map<String, dynamic>> aiLogs = [];
      try {
        final aiLogsResp = await _supabase.from('ai_usage_logs').select('''
          id, school_id, student_id, model, prompt_tokens, completion_tokens, total_tokens, cost_usd, latency_ms, status, created_at,
          school:schools(name)
        ''').order('created_at', ascending: false).limit(100);
        aiLogs = List<Map<String, dynamic>>.from(aiLogsResp);
      } catch (e) {
        debugPrint('PlatformNotifier.loadAll: aiLogs error: $e');
      }

      // 6. Audit Logs
      List<Map<String, dynamic>> auditLogs = [];
      try {
        final auditResp = await _supabase.from('audit_logs').select('''
          id, school_id, actor_id, actor_role, action, target_table, target_id, created_at,
          school:schools(name)
        ''').order('created_at', ascending: false).limit(100);
        auditLogs = List<Map<String, dynamic>>.from(auditResp);
      } catch (e) {
        debugPrint('PlatformNotifier.loadAll: auditLogs error: $e');
      }

      // 7. Bug Reports (primary bug_reports table + any fallback rows in suggestions)
      final bugReports = await _fetchAndEnrichBugReports(schoolsHint: schools);

      // 8. Real AI Spend & KPIs (using safe _extractMap helper)
      double mrr = 0.0;
      double quotasAiSpend = 0.0;
      int quotasTokens = 0;
      for (final s in schools) {
        final sub = _extractMap(s['school_subscriptions']);
        if (sub != null) {
          final plan = _extractMap(sub['plan']);
          if (plan != null &&
              (sub['status'] == 'active' || sub['status'] == 'trial')) {
            mrr += (plan['price_tnd_monthly'] as num?)?.toDouble() ?? 0.0;
          }
        }
        final quota = _extractMap(s['ai_school_quotas']);
        if (quota != null) {
          quotasAiSpend +=
              (quota['spent_current_month_usd'] as num?)?.toDouble() ?? 0.0;
          quotasTokens +=
              (quota['tokens_current_month'] as num?)?.toInt() ?? 0;
        }
      }

      double logsSpend = 0.0;
      int logsTokens = 0;
      for (final log in aiLogs) {
        logsSpend += (log['cost_usd'] as num?)?.toDouble() ?? 0.0;
        logsTokens += (log['total_tokens'] as num?)?.toInt() ?? 0;
      }

      final realAiSpend = quotasAiSpend > logsSpend ? quotasAiSpend : logsSpend;
      final realAiTokens = quotasTokens > logsTokens ? quotasTokens : logsTokens;

      // 9. Zero Trust Security Events & Observability SLOs
      List<Map<String, dynamic>> securityEvents = [];
      try {
        final secResp = await _supabase
            .from('security_events')
            .select('*')
            .order('created_at', ascending: false)
            .limit(100);
        securityEvents = List<Map<String, dynamic>>.from(secResp);
      } catch (e) {
        debugPrint('PlatformNotifier.loadAll: security_events error: $e');
      }

      Map<String, dynamic>? sloMetrics;
      try {
        final rpcSlo = await _supabase.rpc('get_system_slo_and_security_metrics');
        if (rpcSlo != null) {
          sloMetrics = Map<String, dynamic>.from(rpcSlo as Map);
        }
      } catch (e) {
        debugPrint('PlatformNotifier.loadAll: get_system_slo_and_security_metrics error: $e');
      }

      _currentState = _currentState.copyWith(
        isLoading: false,
        errorMessage: null,
        schools: schools,
        plans: plans,
        invoices: invoices,
        pendingPayments: pendingPayments,
        recentAiLogs: aiLogs,
        auditLogs: auditLogs,
        bugReports: bugReports,
        securityEvents: securityEvents,
        sloMetrics: sloMetrics,
        platformSettings: settings,
        kpis: {
          'totalSchools': schools.length,
          'activeSchools':
              schools.where((s) => s['is_active'] == true).length,
          'mrrTnd': mrr,
          'aiSpendUsd': realAiSpend,
          'aiTokensMonth': realAiTokens,
          'pendingCount': pendingPayments.length,
          'bugReportsCount': bugReports.length,
          'openBugsCount': bugReports
              .where((b) =>
                  b['status'] != 'resolved' && b['status'] != 'closed')
              .length,
        },
      );
      try {
        state = _currentState;
      } catch (_) {}
    } catch (_) {
      _currentState = _currentState.copyWith(
        isLoading: false,
        errorMessage: null,
      );
      try {
        state = _currentState;
      } catch (_) {}
    }
  }

  static String _normalizeBugStatus(dynamic rawStatus) {
    final s = (rawStatus ?? 'open').toString().toLowerCase().trim();
    switch (s) {
      case 'replied':
      case 'resolved':
        return 'resolved';
      case 'closed':
        return 'closed';
      case 'read':
      case 'in_progress':
        return 'in_progress';
      case 'sent':
      case 'open':
      default:
        return 'open';
    }
  }

  static String _mapConsoleStatusToSuggestionEnum(String consoleStatus) {
    switch (consoleStatus.toLowerCase().trim()) {
      case 'in_progress':
        return 'read';
      case 'resolved':
      case 'closed':
        return 'replied';
      case 'open':
      default:
        return 'sent';
    }
  }

  static String _inferBugCategory(Map<String, dynamic> row) {
    final rawCat = row['category']?.toString().trim() ?? '';
    if (rawCat.isNotEmpty) return rawCat;
    final text = '${row['body'] ?? ''} ${row['message'] ?? ''}'.toLowerCase();
    if (text.contains('visuel') || text.contains('visual')) return 'visual';
    if (text.contains('crash') || text.contains('blocage')) return 'crash';
    if (text.contains('fonctionnel') || text.contains('functional')) {
      return 'functional';
    }
    return 'other';
  }

  @visibleForTesting
  Future<List<Map<String, dynamic>>> fetchBugReportsForTesting({
    List<Map<String, dynamic>>? schoolsHint,
  }) =>
      _fetchAndEnrichBugReports(schoolsHint: schoolsHint);

  Future<void> refreshBugReports() async {
    if (_isRefreshingBugs) return;
    _isRefreshingBugs = true;
    try {
      final user = _supabase.auth.currentUser;
      if (user == null && testSupabaseClient == null) return;
      final base = _safeState;
      final bugReports = await _fetchAndEnrichBugReports(
        schoolsHint: base.schools,
      );
      final updatedKpis = Map<String, dynamic>.from(base.kpis);
      updatedKpis['bugReportsCount'] = bugReports.length;
      updatedKpis['openBugsCount'] = bugReports
          .where((b) => b['status'] != 'resolved' && b['status'] != 'closed')
          .length;
      _currentState = base.copyWith(
        bugReports: bugReports,
        kpis: updatedKpis,
      );
      try {
        state = _currentState;
      } catch (_) {}
    } catch (e) {
      debugPrint('PlatformNotifier.refreshBugReports note: $e');
    } finally {
      _isRefreshingBugs = false;
    }
  }

  Future<List<Map<String, dynamic>>> _fetchAndEnrichBugReports({
    List<Map<String, dynamic>>? schoolsHint,
  }) async {
    final List<Map<String, dynamic>> combined = [];
    final Set<String> migratedSuggestionIds = {};

    // 1. Primary bug_reports table
    try {
      List<Map<String, dynamic>> primaryRows = [];
      try {
        final brResp = await _supabase
            .from('bug_reports')
            .select('''
              *,
              schools:school_id(name, code, logo_url)
            ''')
            .order('created_at', ascending: false);
        primaryRows = List<Map<String, dynamic>>.from(brResp);
      } catch (_) {
        final brRespSimple = await _supabase
            .from('bug_reports')
            .select('*')
            .order('created_at', ascending: false);
        primaryRows = List<Map<String, dynamic>>.from(brRespSimple);
      }
      for (final row in primaryRows) {
        final srcId = row['source_suggestion_id']?.toString();
        if (srcId != null && srcId.isNotEmpty) {
          migratedSuggestionIds.add(srcId);
        }
        combined.add({
          ...row,
          'status': _normalizeBugStatus(row['status']),
        });
      }
    } catch (e) {
      debugPrint('bug_reports table read note (fallback still checked): $e');
    }

    // 2. Fallback / unmigrated bug reports stored in suggestions
    try {
      List<dynamic> suggRows = [];
      try {
        suggRows = await _supabase
            .from('suggestions')
            .select(
              'id, student_id, school_id, subject, title, message, body, suggestion_type, status, has_attachment, attachment_url, student_name, student_code, created_at',
            )
            .or('suggestion_type.eq.bug_report,suggestion_type.eq.bug')
            .order('created_at', ascending: false);
      } catch (_) {
        final rawRows = await _supabase
            .from('suggestions')
            .select('id, student_id, school_id, subject, message, status, attachment_url, created_at')
            .order('created_at', ascending: false)
            .limit(100);
        suggRows = List<Map<String, dynamic>>.from(rawRows).where((s) {
          final msg = (s['message'] ?? '').toString().toUpperCase();
          final subj = (s['subject'] ?? '').toString().toUpperCase();
          return msg.contains('[BUG REPORT') || subj.contains('[BUG REPORT');
        }).toList();
      }

      final unmigrated = List<Map<String, dynamic>>.from(suggRows).where((s) {
        final id = s['id']?.toString() ?? '';
        return id.isNotEmpty && !migratedSuggestionIds.contains(id);
      }).toList();

      final Map<String, List<String>> extraAttachmentsBySuggestion = {};
      final attachIds = unmigrated
          .where((s) => s['has_attachment'] == true)
          .map((s) => s['id']?.toString())
          .whereType<String>()
          .toList();
      if (attachIds.isNotEmpty) {
        try {
          final attRows = await _supabase
              .from('suggestion_attachments')
              .select('suggestion_id, file_url')
              .inFilter('suggestion_id', attachIds);
          for (final a in attRows) {
            final sid = a['suggestion_id']?.toString();
            final url = a['file_url']?.toString().trim();
            if (sid != null && url != null && url.isNotEmpty) {
              extraAttachmentsBySuggestion.putIfAbsent(sid, () => []).add(url);
            }
          }
        } catch (_) {}
      }

      for (final s in unmigrated) {
        final sid = s['id'].toString();
        final urls = <String>[];
        final singleUrl = s['attachment_url']?.toString().trim() ?? '';
        if (singleUrl.isNotEmpty) urls.add(singleUrl);
        for (final extra in (extraAttachmentsBySuggestion[sid] ?? const <String>[])) {
          if (!urls.contains(extra)) urls.add(extra);
        }
        final title = (s['title']?.toString().trim().isNotEmpty == true)
            ? s['title'].toString().trim()
            : (s['subject']?.toString().trim() ?? 'Signalement');
        final desc = (s['body']?.toString().trim().isNotEmpty == true)
            ? s['body'].toString()
            : (s['message']?.toString() ?? '');
        combined.add({
          'id': sid,
          'user_id': s['student_id'],
          'school_id': s['school_id'],
          'student_name': s['student_name'],
          'student_code': s['student_code'],
          'title': title,
          'description': desc,
          'category': _inferBugCategory(s),
          'attachment_urls': urls,
          'status': _normalizeBugStatus(s['status']),
          'created_at': s['created_at'],
          'schools': null,
          '_source': 'suggestions',
        });
      }
    } catch (e) {
      debugPrint('suggestions bug fallback read note: $e');
    }

    combined.sort((a, b) {
      final da = (a['created_at'] ?? '').toString();
      final db = (b['created_at'] ?? '').toString();
      return db.compareTo(da);
    });

    // 3. Enrich with reporter profile and school name
    final schoolNameById = <String, String>{};
    for (final sch in (schoolsHint ?? const <Map<String, dynamic>>[])) {
      final sid = sch['id']?.toString();
      final name = sch['name']?.toString();
      if (sid != null && sid.isNotEmpty && name != null && name.isNotEmpty) {
        schoolNameById[sid] = name;
      }
    }

    try {
      final userIds = combined
          .map((b) => b['user_id'])
          .where((id) => id != null && id.toString().isNotEmpty)
          .map((id) => id.toString())
          .toSet()
          .toList();

      Map<String, dynamic> userMap = {};
      if (userIds.isNotEmpty) {
        final usersData = await _supabase
            .from('users')
            .select(
              'id, full_name, phone, email, student_code, role, school_id, schools:school_id(name)',
            )
            .inFilter('id', userIds);

        userMap = {for (final u in usersData) u['id'].toString(): u};
      }

      return combined.map((b) {
        final uid = b['user_id']?.toString();
        final u = uid != null ? userMap[uid] : null;
        final schoolObj = _extractMap(b['schools']) ?? _extractMap(u?['schools']);
        final deviceInfo = _extractMap(b['device_info']);
        final role = (u?['role'] ?? deviceInfo?['role'] ?? 'student').toString();
        final descUpper = (b['description'] ?? '').toString().toUpperCase();
        final codeUpper = (b['student_code'] ?? u?['student_code'] ?? '')
            .toString()
            .toUpperCase();
        final isAdminish = role == 'admin' ||
            role == 'owner' ||
            role == 'staff' ||
            role == 'super_admin' ||
            codeUpper.startsWith('ADMIN') ||
            descUpper.contains('BUG REPORT ADMIN');
        final source = (deviceInfo?['source'] ??
                (isAdminish ? 'admin_dashboard' : 'student_app'))
            .toString();
        final sid = (b['school_id'] ?? u?['school_id'])?.toString();
        final resolvedSchoolName = schoolObj?['name'] ??
            (sid != null ? schoolNameById[sid] : null) ??
            deviceInfo?['school_name'] ??
            b['school_name'] ??
            'Non spécifié';

        return {
          ...b,
          'reporter_phone':
              u?['phone'] ?? deviceInfo?['reporter_phone'] ?? b['reporter_phone'],
          'reporter_email':
              u?['email'] ?? deviceInfo?['reporter_email'] ?? b['reporter_email'],
          'reporter_role': role,
          'reporter_source': source,
          'student_name':
              b['student_name'] ?? u?['full_name'] ?? 'Utilisateur',
          'student_code': b['student_code'] ?? u?['student_code'],
          'school_name': resolvedSchoolName,
        };
      }).toList();
    } catch (_) {
      return combined.map((b) {
        final sid = b['school_id']?.toString();
        return {
          ...b,
          'school_name': (sid != null ? schoolNameById[sid] : null) ??
              b['school_name'] ??
              'Non spécifié',
        };
      }).toList();
    }
  }

  /// Pillar 4: 1-click action to terminate session context and lock account
  Future<bool> killSessionOrLockAccount(String userId, {String? reason}) async {
    try {
      await _supabase.rpc('kill_session_or_lock_account', params: {
        'p_user_id': userId,
        'p_reason': reason ?? 'Security mitigation initiated from Console',
      });
      await loadAll();
      return true;
    } catch (e) {
      debugPrint('killSessionOrLockAccount error: $e');
      return false;
    }
  }

  void _applyLocalBugReportStatus(String id, String newStatus) {
    final base = _safeState;
    final updated = base.bugReports.map((br) {
      if (br['id'] == id) {
        return {...br, 'status': newStatus};
      }
      return br;
    }).toList();
    final updatedKpis = Map<String, dynamic>.from(base.kpis);
    updatedKpis['bugReportsCount'] = updated.length;
    updatedKpis['openBugsCount'] = updated
        .where((b) => b['status'] != 'resolved' && b['status'] != 'closed')
        .length;
    _currentState = base.copyWith(
      bugReports: updated,
      kpis: updatedKpis,
    );
    try {
      state = _currentState;
    } catch (_) {}
  }

  Future<void> updateBugReportStatus(
    String id,
    String newStatus, {
    bool isFallback = false,
  }) async {
    try {
      if (isFallback) {
        await _supabase
            .from('suggestions')
            .update({'status': _mapConsoleStatusToSuggestionEnum(newStatus)})
            .eq('id', id);
      } else {
        await _supabase
            .from('bug_reports')
            .update({
              'status': newStatus,
              'updated_at': DateTime.now().toIso8601String(),
            })
            .eq('id', id);
      }
      _applyLocalBugReportStatus(id, newStatus);
    } catch (e) {
      try {
        await _supabase
            .from('suggestions')
            .update({'status': _mapConsoleStatusToSuggestionEnum(newStatus)})
            .eq('id', id);
        _applyLocalBugReportStatus(id, newStatus);
      } catch (_) {}
    }
  }

  Future<String?> pickAndUploadSchoolLogo({String? schoolId}) async {
    final picker = ImagePicker();
    final image = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 512,
      maxHeight: 512,
    );
    if (image == null) return null;

    final bytes = await image.readAsBytes();
    final name = image.name;
    var ext = 'png';
    if (name.contains('.')) {
      final candidate = name.split('.').last.toLowerCase();
      if (candidate.isNotEmpty && !candidate.contains('/')) ext = candidate;
    } else if (image.mimeType != null && image.mimeType!.contains('/')) {
      final sub = image.mimeType!.split('/').last.toLowerCase();
      ext = sub == 'jpeg' ? 'jpg' : sub;
    }

    final mimeType = image.mimeType ??
        switch (ext) {
          'jpg' || 'jpeg' => 'image/jpeg',
          'webp' => 'image/webp',
          'gif' => 'image/gif',
          _ => 'image/png',
        };

    final sanitizedId =
        (schoolId ?? 'new').replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final storagePath =
        'logos/${sanitizedId}_${DateTime.now().millisecondsSinceEpoch}.$ext';

    await _supabase.storage.from('profiles').uploadBinary(
          storagePath,
          bytes,
          fileOptions: FileOptions(contentType: mimeType),
        );

    return _supabase.storage.from('profiles').getPublicUrl(storagePath);
  }

  Future<bool> updateSchoolBranding({
    required String schoolId,
    String? logoUrl,
    bool clearLogo = false,
  }) async {
    try {
      await _supabase.from('schools').update({
        'logo_url': clearLogo ? null : logoUrl,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', schoolId);
      await loadAll();
      return true;
    } catch (e) {
      _setErrorMessage('Erreur mise à jour logo: ${_formatMutationError(e)}');
      return false;
    }
  }

  Future<bool> createSchool({
    required String name,
    String? code,
    required String email,
    String? directorPhone,
    String? address,
    String? logoUrl,
    required String directorName,
    required String directorEmail,
    required String directorPassword,
    required String planId,
    String billingCycle = 'monthly',
    double initialAiBudgetUsd = 20.00,
    int dailyAiMessages = 30,
    int? maxStudents,
  }) async {
    final res = await createSchoolWithResult(
      name: name,
      code: code,
      email: email,
      directorPhone: directorPhone,
      address: address,
      logoUrl: logoUrl,
      directorName: directorName,
      directorEmail: directorEmail,
      directorPassword: directorPassword,
      planId: planId,
      billingCycle: billingCycle,
      initialAiBudgetUsd: initialAiBudgetUsd,
      dailyAiMessages: dailyAiMessages,
      maxStudents: maxStudents,
    );
    return res != null;
  }

  /// Creates a school and its director (`owner`) user, returning the verified
  /// created credentials map on success or `null` on failure.
  Future<Map<String, dynamic>?> createSchoolWithResult({
    required String name,
    String? code,
    required String email,
    String? directorPhone,
    String? address,
    String? logoUrl,
    required String directorName,
    required String directorEmail,
    required String directorPassword,
    required String planId,
    String billingCycle = 'monthly',
    double initialAiBudgetUsd = 20.00,
    int dailyAiMessages = 30,
    int? maxStudents,
  }) async {
    String? createdSchoolId;
    try {
      final cleanName = name.trim();
      final cleanSchoolEmail = email.trim().toLowerCase();
      final cleanDirectorEmail = directorEmail.trim().toLowerCase();
      final cleanDirectorName = directorName.trim();
      final cleanDirectorPassword = directorPassword.trim();
      final cleanPhone = directorPhone?.trim();

      if (cleanDirectorEmail.isEmpty) {
        throw Exception('L\'email de connexion du directeur est obligatoire.');
      }
      if (cleanDirectorPassword.length < 8) {
        throw Exception(
          'Le mot de passe du directeur doit comporter au moins 8 caractères.',
        );
      }

      // Pre-check director email uniqueness before creating any school row.
      final existingUser = await _supabase
          .from('users')
          .select('id')
          .ilike('email', cleanDirectorEmail)
          .maybeSingle();
      if (existingUser != null) {
        throw Exception(
          'L\'email "$cleanDirectorEmail" est déjà utilisé par un autre compte.',
        );
      }

      final effectiveCode =
          (code != null && code.trim().isNotEmpty ? code : cleanName)
              .toLowerCase()
              .replaceAll(RegExp(r'[^a-z0-9]'), '');

      // Check if an abandoned/incomplete school exists with this code (0 users)
      // from a previous crashed creation, and clean it up before inserting.
      try {
        final existingSchool = await _supabase
            .from('schools')
            .select('id')
            .eq('code', effectiveCode)
            .maybeSingle();

        if (existingSchool != null) {
          final existingId = existingSchool['id'] as String;
          final users = await _supabase
              .from('users')
              .select('id')
              .eq('school_id', existingId);
          if (users.isEmpty) {
            debugPrint(
              '[Console] Cleaning up orphan school $existingId with code $effectiveCode',
            );
            await _supabase.from('schools').delete().eq('id', existingId);
          }
        }
      } catch (cleanErr) {
        debugPrint('[Console] Pre-cleanup check warning (non-fatal): $cleanErr');
      }

      final school = await _supabase.from('schools').insert({
        'name': cleanName,
        'code': effectiveCode,
        'email': cleanSchoolEmail,
        if (cleanPhone != null && cleanPhone.isNotEmpty) 'phone': cleanPhone,
        if (address != null && address.isNotEmpty) 'address': address.trim(),
        if (logoUrl != null && logoUrl.isNotEmpty) 'logo_url': logoUrl,
        'is_active': true,
      }).select().single();

      createdSchoolId = school['id'] as String;
      final schoolId = createdSchoolId;

      await _supabase.from('ai_school_quotas').upsert({
        'school_id': schoolId,
        'monthly_budget_usd': initialAiBudgetUsd,
        'spent_current_month_usd': 0.0,
        'tokens_current_month': 0,
        'daily_messages_per_student': dailyAiMessages,
        'is_quota_exceeded': false,
        'kill_switch_enabled': false,
      }, onConflict: 'school_id');

      // The trigger 'trigger_school_subscription_auto' automatically creates a trial
      // subscription row in school_subscriptions upon school insertion.
      // We must specify onConflict: 'school_id' (or update) to avoid 23505 unique constraint violation.
      try {
        await _supabase.from('school_subscriptions').upsert({
          'school_id': schoolId,
          'plan_id': planId,
          'status': 'active',
          'billing_cycle': billingCycle,
          'current_period_start': DateTime.now().toIso8601String(),
          'current_period_end': billingCycle == 'yearly'
              ? DateTime.now().add(const Duration(days: 365)).toIso8601String()
              : DateTime.now().add(const Duration(days: 30)).toIso8601String(),
          if (maxStudents != null) 'notes': 'Capacité max élèves: $maxStudents',
          'updated_at': DateTime.now().toIso8601String(),
        }, onConflict: 'school_id');
      } catch (subErr) {
        debugPrint('[Console] Upsert onConflict error ($subErr), falling back to update:');
        await _supabase.from('school_subscriptions').update({
          'plan_id': planId,
          'status': 'active',
          'billing_cycle': billingCycle,
          'current_period_start': DateTime.now().toIso8601String(),
          'current_period_end': billingCycle == 'yearly'
              ? DateTime.now().add(const Duration(days: 365)).toIso8601String()
              : DateTime.now().add(const Duration(days: 30)).toIso8601String(),
          if (maxStudents != null) 'notes': 'Capacité max élèves: $maxStudents',
          'updated_at': DateTime.now().toIso8601String(),
        }).eq('school_id', schoolId);
      }

      final userResult = await UserManagementService.createUser(
        email: cleanDirectorEmail,
        password: cleanDirectorPassword,
        fullName: cleanDirectorName,
        phone: cleanPhone,
        role: 'owner',
        schoolId: schoolId,
        forcePasswordChange: true,
      );

      if (userResult['success'] != true) {
        throw Exception(userResult['error'] ?? 'Échec création directeur');
      }

      final createdUser = _extractMap(userResult['user']);
      final returnedEmail =
          (createdUser?['email']?.toString() ?? '').trim().toLowerCase();
      if (returnedEmail.isNotEmpty && returnedEmail != cleanDirectorEmail) {
        throw Exception(
          'Email du directeur incohérent ($returnedEmail au lieu de $cleanDirectorEmail).',
        );
      }

      // Pre-seed default educational data (Collège/Lycée system, without partitions, empty classes)
      try {
        await SchoolDataSeeder.seedSchool(
          client: _supabase,
          schoolId: schoolId,
        );
      } catch (seederErr) {
        debugPrint('[Console] SchoolDataSeeder warning (non-fatal): $seederErr');
      }

      await loadAll();
      return {
        'schoolId': schoolId,
        'schoolName': cleanName,
        'schoolEmail': cleanSchoolEmail,
        'directorUserId': createdUser?['id']?.toString(),
        'directorName': cleanDirectorName,
        'directorEmail': returnedEmail.isNotEmpty ? returnedEmail : cleanDirectorEmail,
        'directorPassword': cleanDirectorPassword,
      };
    } catch (e) {
      debugPrint('[Console] createSchool failed: $e');
      if (createdSchoolId != null) {
        try {
          final users = await _supabase.from('users').select('id').eq('school_id', createdSchoolId);
          if (users.isEmpty) {
            debugPrint('[Console] Rolling back incomplete school $createdSchoolId');
            await _supabase.from('schools').delete().eq('id', createdSchoolId);
          }
        } catch (rollbackErr) {
          debugPrint('[Console] Rollback error: $rollbackErr');
        }
      }
      _currentState = _currentState.copyWith(errorMessage: 'Échec création école: $e');
      try { state = _currentState; } catch (_) {}
      return null;
    }
  }

  Future<bool> createSubscriptionPlan({
    required String code,
    required String name,
    required String description,
    required double priceTndMonthly,
    required double priceTndYearly,
    required double priceEurMonthly,
    required int maxStudents,
    double maxStorageGb = 20.0,
    int dailyAiMessages = 30,
    int monthlyAiTokenBudget = 5000000,
    bool hasWhiteLabel = false,
    bool hasPrioritySupport = false,
    String pricingModel = 'monthly_fixed', // 'monthly_fixed' | 'per_student' | 'custom'
  }) async {
    try {
      final cleanCode = (code.trim().isNotEmpty ? code : name)
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9_-]'), '');

      await _supabase.from('subscription_plans').insert({
        'code': cleanCode,
        'name': name,
        'description': '[$pricingModel] $description',
        'price_tnd_monthly': priceTndMonthly,
        'price_tnd_yearly': priceTndYearly,
        'price_eur_monthly': priceEurMonthly,
        'max_students': maxStudents,
        'max_storage_gb': maxStorageGb,
        'daily_ai_messages_per_student': dailyAiMessages,
        'monthly_ai_token_budget_school': monthlyAiTokenBudget,
        'has_white_label': hasWhiteLabel,
        'has_priority_support': hasPrioritySupport,
        'is_active': true,
      });

      await loadAll();
      return true;
    } catch (e) {
      _currentState = _currentState.copyWith(errorMessage: 'Erreur création plan: $e');
      try { state = _currentState; } catch (_) {}
      return false;
    }
  }

  Future<bool> updateSchoolAiQuota({
    required String schoolId,
    required double monthlyBudgetUsd,
    int? dailyMessagesPerStudent,
    bool? killSwitchEnabled,
  }) async {
    try {
      final current = await _supabase
          .from('ai_school_quotas')
          .select('spent_current_month_usd')
          .eq('school_id', schoolId)
          .maybeSingle();
      final spent = (current?['spent_current_month_usd'] as num?)?.toDouble() ?? 0.0;
      final isExceeded = spent >= monthlyBudgetUsd;

      await _supabase.from('ai_school_quotas').upsert({
        'school_id': schoolId,
        'monthly_budget_usd': monthlyBudgetUsd,
        if (dailyMessagesPerStudent != null)
          'daily_messages_per_student': dailyMessagesPerStudent,
        if (killSwitchEnabled != null)
          'kill_switch_enabled': killSwitchEnabled,
        'is_quota_exceeded': isExceeded,
        'updated_at': DateTime.now().toIso8601String(),
      });

      await loadAll();
      return true;
    } catch (e) {
      _currentState = _currentState.copyWith(errorMessage: 'Erreur quota IA: $e');
      try { state = _currentState; } catch (_) {}
      return false;
    }
  }

  Future<bool> updateSchoolSubscriptionPlan({
    required String schoolId,
    required String planId,
    String? billingCycle,
  }) async {
    try {
      await _supabase.from('school_subscriptions').update({
        'plan_id': planId,
        if (billingCycle != null) 'billing_cycle': billingCycle,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('school_id', schoolId);

      await loadAll();
      return true;
    } catch (e) {
      _currentState = _currentState.copyWith(errorMessage: 'Erreur plan: $e');
      try { state = _currentState; } catch (_) {}
      return false;
    }
  }

  Future<Map<String, dynamic>?> createDetailedInvoice({
    required String schoolId,
    required String invoiceNumber,
    required String issueDate,
    required String dueDate,
    required String clientName,
    required String issuerName,
    required String issuerCountry,
    required String matriculeFiscale,
    required List<Map<String, dynamic>> items,
    required double totalHt,
    required double tvaRate,
    required double tvaAmount,
    required double timbreFiscal,
    required double totalTtc,
    required double netToPay,
    required String amountInWords,
  }) async {
    try {
      final notesData = {
        'invoice_number': invoiceNumber,
        'client_name': clientName,
        'issuer_name': issuerName,
        'issuer_country': issuerCountry,
        'matricule_fiscale': matriculeFiscale,
        'items': items,
        'total_ht': totalHt,
        'tva_rate': tvaRate,
        'tva_amount': tvaAmount,
        'timbre_fiscal': timbreFiscal,
        'total_ttc': totalTtc,
        'net_to_pay': netToPay,
        'amount_in_words': amountInWords,
      };

      final inserted = await _supabase.from('invoices').insert({
        'invoice_number': invoiceNumber,
        'school_id': schoolId,
        'amount': netToPay,
        'currency': 'TND',
        'status': 'issued',
        'issue_date': issueDate,
        'due_date': dueDate,
        'notes': jsonEncode(notesData),
      }).select().single();

      await loadAll();
      return inserted;
    } catch (e) {
      _currentState = _currentState.copyWith(errorMessage: 'Erreur facture: $e');
      try { state = _currentState; } catch (_) {}
      return null;
    }
  }

  void _setErrorMessage(String message) {
    _currentState = _currentState.copyWith(errorMessage: message);
    try {
      state = _currentState;
    } catch (_) {}
  }

  String _formatMutationError(Object error) {
    if (error is PostgrestException) {
      final parts = <String>[
        error.message,
        if (error.details != null && error.details.toString().trim().isNotEmpty)
          error.details.toString(),
      ];
      return parts.join(' — ');
    }
    return error.toString();
  }

  bool _isMissingRpcError(Object error) {
    if (error is! PostgrestException) return false;
    final msg = error.message.toLowerCase();
    return error.code == 'PGRST202' ||
        error.code == '42883' ||
        msg.contains('could not find the function') ||
        msg.contains('does not exist');
  }

  Future<bool> toggleSchoolStatus(String schoolId, bool isActive) async {
    return updateSchoolSubscriptionStatus(
      schoolId,
      isActive ? 'active' : 'suspended',
    );
  }

  Future<bool> updateSchoolSubscriptionStatus(
    String schoolId,
    String subscriptionStatus,
  ) async {
    try {
      final isSuspended =
          subscriptionStatus == 'suspended' || subscriptionStatus == 'cancelled';
      bool rpcSucceeded = false;

      try {
        final rpcRes = await _supabase.rpc('super_admin_set_school_status', params: {
          'p_school_id': schoolId,
          'p_subscription_status': subscriptionStatus,
        });
        if (rpcRes is Map) {
          if (rpcRes['success'] == true) {
            rpcSucceeded = true;
          } else {
            _setErrorMessage(
              rpcRes['error']?.toString() ?? 'Erreur statut abonnement.',
            );
            return false;
          }
        }
      } catch (rpcErr) {
        if (!_isMissingRpcError(rpcErr)) {
          _setErrorMessage('Erreur statut abonnement: ${_formatMutationError(rpcErr)}');
          return false;
        }
        debugPrint('[Console] RPC super_admin_set_school_status not deployed yet, using table fallback.');
      }

      if (!rpcSucceeded) {
        await _supabase.from('schools').update({
          'is_active': !isSuspended,
          'updated_at': DateTime.now().toIso8601String(),
        }).eq('id', schoolId);

        await _supabase.from('school_subscriptions').update({
          'status': subscriptionStatus,
          'updated_at': DateTime.now().toIso8601String(),
        }).eq('school_id', schoolId);

        await _supabase.from('ai_school_quotas').update({
          'kill_switch_enabled': isSuspended,
          'updated_at': DateTime.now().toIso8601String(),
        }).eq('school_id', schoolId);
      }

      await loadAll();
      return true;
    } catch (e) {
      _setErrorMessage('Erreur statut abonnement: ${_formatMutationError(e)}');
      return false;
    }
  }

  Future<bool> verifyPayment(String paymentId) async {
    try {
      final uid = _supabase.auth.currentUser?.id;
      final res = await _supabase.rpc('verify_invoice_payment', params: {
        'p_payment_id': paymentId,
        'p_verifier_id': uid,
      });
      if (res != null && res['success'] == true) {
        await loadAll();
        return true;
      }
      _setErrorMessage(
        (res is Map ? res['error']?.toString() : null) ?? 'Échec validation paiement.',
      );
      return false;
    } catch (e) {
      _setErrorMessage('Erreur validation: ${_formatMutationError(e)}');
      return false;
    }
  }

  Future<bool> toggleAiKillSwitch(bool enabled) async {
    try {
      await _supabase.from('platform_settings').update({
        'global_ai_kill_switch': enabled,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', 1);
      await loadAll();
      return true;
    } catch (e) {
      _setErrorMessage('Erreur kill-switch: ${_formatMutationError(e)}');
      return false;
    }
  }

  Future<bool> updatePlatformSettings({
    required String defaultAiModel,
    required String fallbackAiModel,
    required String supportEmail,
    required String platformFeeCurrency,
  }) async {
    try {
      await _supabase.from('platform_settings').update({
        'default_ai_model': defaultAiModel,
        'fallback_ai_model': fallbackAiModel,
        'support_email': supportEmail,
        'platform_fee_currency': platformFeeCurrency,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', 1);
      await loadAll();
      return true;
    } catch (e) {
      _currentState = _currentState.copyWith(errorMessage: 'Settings update error: $e');
      try {
        state = _currentState;
      } catch (_) {}
      return false;
    }
  }

  Future<bool> issueManualInvoice({
    required String schoolId,
    required double amount,
    required String dueDate,
    String? notes,
  }) async {
    try {
      final invNumResp = await _supabase.rpc('generate_invoice_number');
      final invNum = (invNumResp as String?) ?? 'INV-${DateTime.now().year}-MANUAL';

      await _supabase.from('invoices').insert({
        'invoice_number': invNum,
        'school_id': schoolId,
        'amount': amount,
        'currency': 'TND',
        'status': 'issued',
        'issue_date': DateTime.now().toIso8601String().split('T')[0],
        'due_date': dueDate,
        'notes': notes ?? 'Facturation manuelle console plateforme',
      });
      await loadAll();
      return true;
    } catch (e) {
      _setErrorMessage('Erreur: ${_formatMutationError(e)}');
      return false;
    }
  }
}
