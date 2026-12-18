import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/arabic_typography.dart';
import '../../../core/theme/responsive.dart';
import '../../../core/utils/bidi_text_helper.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../widgets/ios_loader.dart';
import '../../widgets/bouncing_wrapper.dart';
import '../../widgets/school_logo_widget.dart';
import '../../widgets/ios_bounce_zoom_transition.dart';
import '../../providers/auth_provider.dart';
import '../../providers/avatar_provider.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _emailFocusNode = FocusNode();
  final _passwordFocusNode = FocusNode();
  final _emailFieldKey = GlobalKey();
  final _passwordFieldKey = GlobalKey();
  final _scrollController = ScrollController();
  bool _obscurePassword = true;
  Timer? _resetStatusTimer;
  bool _hasPendingReset = false;
  bool _isCheckingResetStatus = false;
  bool _isManualResetRefreshing = false;
  bool _isResetPopupOpen = false;
  AuthNotifier? _authNotifier;
  late final AnimationController _reloadSpinController;

  @override
  void initState() {
    super.initState();
    _authNotifier = ref.read(authProvider.notifier);
    _reloadSpinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    WidgetsBinding.instance.addObserver(this);
    _emailFocusNode.addListener(_onFocusChange);
    _passwordFocusNode.addListener(_onFocusChange);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initPendingResetPolling();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkPendingResetStatus();
    }
  }

  void _onFocusChange() {
    if (_emailFocusNode.hasFocus) {
      _scrollToField(_emailFieldKey);
    } else if (_passwordFocusNode.hasFocus) {
      _scrollToField(_passwordFieldKey);
    }
  }

  void _scrollToField(GlobalKey key) {
    Future.delayed(const Duration(milliseconds: 140), () {
      if (!mounted) return;
      final ctx = key.currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.5,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _resetStatusTimer?.cancel();
    _reloadSpinController.dispose();
    _authNotifier?.stopPendingResetBroadcast();
    _emailFocusNode.removeListener(_onFocusChange);
    _passwordFocusNode.removeListener(_onFocusChange);
    _emailFocusNode.dispose();
    _passwordFocusNode.dispose();
    _scrollController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handleLogin() async {
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;

    final identifier = _emailController.text.trim();
    final password = _passwordController.text;
    final candidates = await ref
        .read(authProvider.notifier)
        .signInWithIdentifier(identifier, password);

    if (!mounted) return;

    if (candidates != null && candidates.isNotEmpty) {
      final pickedId = await _showSiblingProfilePicker(candidates);
      if (pickedId == null || !mounted) return;
      await ref
          .read(authProvider.notifier)
          .signInWithIdentifier(identifier, password, selectedUserId: pickedId);
      if (!mounted) return;
    }

    final authState = ref.read(authProvider);
    if (!authState.accessDenied && authState.isAuthenticated && mounted) {
      await ref.read(avatarProvider.notifier).reloadForCurrentUser();
      if (mounted) context.go('/');
    }
  }

  Future<String?> _showSiblingProfilePicker(
    List<StudentLoginAccount> accounts,
  ) async {
    final l10n = AppLocalizations.of(context);
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
        ),
        title: Text(
          l10n.translate('choose_student_profile'),
          style: ArabicTypography.subtitleStyle(
            dialogContext,
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF1A1A1A),
          ),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.translate('choose_student_profile_subtitle'),
                style: ArabicTypography.bodyStyle(
                  dialogContext,
                  fontSize: 13.5,
                  color: Colors.grey.shade600,
                ),
              ),
              const SizedBox(height: 14),
              ...accounts.map(
                (acc) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => Navigator.of(dialogContext).pop(acc.id),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF9FAFB),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.grey.shade200),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 18,
                            backgroundColor: const Color(0xFFFF2D78).withValues(alpha: 0.12),
                            child: const Icon(
                              Icons.person_outline_rounded,
                              color: Color(0xFFFF2D78),
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  acc.fullName,
                                  style: ArabicTypography.bodyStyle(
                                    dialogContext,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                    color: const Color(0xFF111827),
                                  ),
                                ),
                                if ((acc.niveauCode != null && acc.niveauCode!.isNotEmpty) ||
                                    (acc.studentCode != null && acc.studentCode!.isNotEmpty))
                                  Text(
                                    [
                                      if (acc.niveauCode != null && acc.niveauCode!.isNotEmpty)
                                        acc.niveauCode!,
                                      if (acc.studentCode != null && acc.studentCode!.isNotEmpty)
                                        acc.studentCode!,
                                    ].join(' • '),
                                    textDirection: TextDirection.ltr,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey.shade600,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: Color(0xFF9CA3AF),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFFF2D78),
            ),
            child: Text(l10n.cancel),
          ),
        ],
      ),
    );
  }

  String _formatLoginError(String rawError, AppLocalizations l10n) {
    final lower = rawError.toLowerCase();
    if (lower.contains('invalid') ||
        lower.contains('credentials') ||
        lower.contains('grant') ||
        lower.contains('password')) {
      return l10n.translate('invalid_credentials');
    }
    if (lower.contains('network') ||
        lower.contains('socket') ||
        lower.contains('connection') ||
        lower.contains('offline')) {
      return l10n.translate('network_error');
    }
    if (lower.contains('schema') ||
        lower.contains('database') ||
        lower.contains('unexpected') ||
        lower.contains('server') ||
        lower.contains('500') ||
        rawError.contains('{')) {
      return l10n.translate('server_error');
    }
    return rawError;
  }

  Future<void> _initPendingResetPolling() async {
    final notifier = ref.read(authProvider.notifier);
    _authNotifier = notifier;
    final hasPending = await notifier.hasPendingPasswordReset();
    if (!mounted) return;
    setState(() => _hasPendingReset = hasPending);
    if (hasPending) {
      _resetStatusTimer?.cancel();
      _resetStatusTimer = Timer.periodic(
        const Duration(seconds: 6),
        (_) => _checkPendingResetStatus(),
      );
      unawaited(
        notifier.subscribePendingResetBroadcast(
          onStatusChanged: () {
            if (mounted) unawaited(_checkPendingResetStatus());
          },
        ),
      );
      await _checkPendingResetStatus();
    } else {
      notifier.stopPendingResetBroadcast();
    }
  }

  Future<void> _checkPendingResetStatus({bool userTriggered = false}) async {
    if (!mounted || _isCheckingResetStatus || _isResetPopupOpen) return;
    _isCheckingResetStatus = true;
    if (userTriggered) {
      setState(() => _isManualResetRefreshing = true);
      _reloadSpinController.repeat();
    }
    try {
      final checkFuture =
          ref.read(authProvider.notifier).checkPendingPasswordResetStatus();
      final Map<String, dynamic>? result;
      if (userTriggered) {
        final responses = await Future.wait<dynamic>([
          checkFuture,
          Future<void>.delayed(const Duration(milliseconds: 850)),
        ]);
        result = responses.first as Map<String, dynamic>?;
      } else {
        result = await checkFuture;
      }
      final stillHasPending =
          await ref.read(authProvider.notifier).hasPendingPasswordReset();
      if (!mounted) return;

      setState(() => _hasPendingReset = stillHasPending);
      if (!stillHasPending) {
        _resetStatusTimer?.cancel();
      }

      if (result == null) return;
      final status = (result['status']?.toString() ?? 'pending').toLowerCase();

      if (status == 'approved') {
        final reqId = result['request_id']?.toString() ?? '';
        final token = result['reset_token']?.toString() ?? '';
        final email = result['email']?.toString() ?? '';
        if (reqId.isNotEmpty && token.isNotEmpty) {
          _showSetNewPasswordDialog(
            requestId: reqId,
            resetToken: token,
            email: email,
          );
        }
      } else if (status == 'rejected') {
        final reason = result['admin_notes']?.toString();
        _showResetRejectedDialog(reason);
      } else if (status == 'expired') {
        await ref.read(authProvider.notifier).clearPendingPasswordReset();
        if (!mounted) return;
        setState(() => _hasPendingReset = false);
        _resetStatusTimer?.cancel();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result['admin_notes']?.toString() ??
                  'La demande précédente a expiré.',
            ),
            backgroundColor: Colors.orange.shade700,
          ),
        );
      } else if (userTriggered && status == 'pending') {
        final l10n = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.translate('reset_pending_banner')),
            backgroundColor: const Color(0xFF3B82F6),
          ),
        );
      }
    } finally {
      _reloadSpinController.stop();
      _reloadSpinController.reset();
      _isCheckingResetStatus = false;
      if (mounted && _isManualResetRefreshing) {
        setState(() => _isManualResetRefreshing = false);
      } else {
        _isManualResetRefreshing = false;
      }
    }
  }

  void _showSetNewPasswordDialog({
    required String requestId,
    required String resetToken,
    required String email,
  }) {
    if (_isResetPopupOpen || !mounted) return;
    _isResetPopupOpen = true;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);

    showGeneralDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      barrierDismissible: true,
      barrierLabel: '',
      transitionDuration: const Duration(milliseconds: 320),
      pageBuilder: (ctx, anim, sec) => _SetNewPasswordDialog(
        email: email,
        l10n: l10n,
      ),
      transitionBuilder: (ctx, anim, sec, child) =>
          buildIosBounceZoomTransition(
        context: ctx,
        animation: anim,
        child: child,
        backdropSigma: 16.0,
        maxFlightBlur: 14.0,
      ),
    ).then((newPwd) async {
      if (newPwd == null || newPwd.isEmpty) return;

      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.translate('password_reset_saving')),
          backgroundColor: const Color(0xFF3B82F6),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(100),
          ),
        ),
      );

      try {
        await ref
            .read(authProvider.notifier)
            .completeApprovedPasswordReset(
              requestId: requestId,
              resetToken: resetToken,
              newPassword: newPwd,
            );
        if (mounted) {
          setState(() {
            _hasPendingReset = false;
            _emailController.clear();
            _passwordController.clear();
          });
          _resetStatusTimer?.cancel();
        }
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            content: Text(l10n.translate('password_updated_success')),
            backgroundColor: const Color(0xFF10B981),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(100),
            ),
          ),
        );
      } catch (e) {
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              e.toString().replaceFirst('Exception: ', ''),
            ),
            backgroundColor: Colors.red,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(100),
            ),
          ),
        );
      }
    }).whenComplete(() {
      _isResetPopupOpen = false;
    });
  }

  void _showResetRejectedDialog(String? reason) {
    if (_isResetPopupOpen || !mounted) return;
    _isResetPopupOpen = true;
    final l10n = AppLocalizations.of(context);
    final cleanReason = reason?.trim() ?? '';

    showGeneralDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      barrierDismissible: true,
      barrierLabel: '',
      transitionDuration: const Duration(milliseconds: 320),
      pageBuilder: (ctx, anim, sec) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(36)),
        contentPadding: const EdgeInsets.fromLTRB(28, 28, 28, 16),
        actionsPadding: const EdgeInsets.fromLTRB(28, 0, 28, 24),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.cancel_rounded,
                size: 46,
                color: Color(0xFFEF4444),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              l10n.translate('reset_rejected_title'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Color(0xFF1E293B),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              l10n.translate('reset_rejected_desc'),
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13.5),
            ),
            if (cleanReason.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.red.shade100),
                ),
                child: Text(
                  '${l10n.translate('rejection_reason_label')}: $cleanReason',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.red.shade800,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFF2D78),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9999),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            ),
            child: Text(l10n.translate('btn_understood')),
          ),
        ],
      ),
      transitionBuilder: (ctx, anim, sec, child) =>
          buildIosBounceZoomTransition(
        context: ctx,
        animation: anim,
        child: child,
        backdropSigma: 16.0,
        maxFlightBlur: 14.0,
      ),
    ).whenComplete(() async {
      _isResetPopupOpen = false;
      await ref
          .read(authProvider.notifier)
          .clearPendingPasswordReset(acknowledgeServer: true);
      if (mounted) {
        setState(() => _hasPendingReset = false);
        _resetStatusTimer?.cancel();
      }
    });
  }

  void _showForgotPasswordDialog(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);

    showGeneralDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      barrierDismissible: true,
      barrierLabel: '',
      transitionDuration: const Duration(milliseconds: 320),
      pageBuilder: (ctx, anim, sec) => _ForgotPasswordDialog(
        l10n: l10n,
        onSubmit: (identifier) async {
          await ref.read(authProvider.notifier).requestPasswordReset(identifier);
        },
      ),
      transitionBuilder: (ctx, anim, sec, child) => buildIosBounceZoomTransition(
        context: ctx,
        animation: anim,
        child: child,
        backdropSigma: 16.0,
        maxFlightBlur: 14.0,
      ),
    ).then((submitted) async {
      if (submitted != true || !mounted) return;
      await _initPendingResetPolling();
      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.translate('request_sent_desc')),
          backgroundColor: const Color(0xFF10B981),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(100),
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FB),
      body: SafeArea(
        child: Stack(
          children: [
            // Ambient pink glow at bottom center
            Positioned(
              bottom: -140,
              left: -180,
              child: IgnorePointer(
                child: Container(
                  width: 560,
                  height: 560,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        const Color(0xFFFF2D78).withValues(alpha: 0.18),
                        const Color(0xFFFF2D78).withValues(alpha: 0.04),
                        const Color(0xFFF5F7FB).withValues(alpha: 0),
                      ],
                      stops: const [0.0, 0.4, 0.65],
                    ),
                  ),
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                return ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
                  child: SingleChildScrollView(
                    controller: _scrollController,
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    physics: const ClampingScrollPhysics(),
                    padding: EdgeInsets.symmetric(horizontal: context.horizontalPadding, vertical: 20),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight - 40 > 0
                            ? constraints.maxHeight - 40
                            : 0,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 440),
                          child: Form(
                            key: _formKey,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Center(
                                  child: Container(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(22),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(alpha: 0.14),
                                          blurRadius: 20,
                                          offset: const Offset(0, 8),
                                        ),
                                      ],
                                    ),
                                    child: SchoolLogoWidget(
                                      logoUrl: null,
                                      size: 84,
                                      borderRadius: BorderRadius.circular(22),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 20),
                                // Title
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    l10n.translate('welcome_portal'),
                                    style: ArabicTypography.headerStyle(
                                      context,
                                      fontSize: context.sp(30),
                                      fontWeight: FontWeight.w700,
                                      color: const Color(0xFF1A1A1A),
                                      letterSpacing: -0.02,
                                      height: 42 / 34,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              const SizedBox(height: 36),
                              // Email / Phone label + field
                              KeyedSubtree(
                                key: _emailFieldKey,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsetsDirectional.only(start: 20, bottom: 8),
                                      child: Text(
                                        l10n.translate('login_identifier_label'),
                                        style: ArabicTypography.bodyStyle(
                                          context,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textSecondary.withValues(alpha: 0.5),
                                        ),
                                      ),
                                    ),
                                    DynamicBidiDirectionBuilder(
                                      controller: _emailController,
                                      emptyFallback: ArabicTypography.isArabic(context)
                                          ? TextDirection.rtl
                                          : TextDirection.ltr,
                                      builder: (ctx, inputDirection) {
                                        final isRtlUi = ArabicTypography.isArabic(ctx);
                                        return TextFormField(
                                          controller: _emailController,
                                          focusNode: _emailFocusNode,
                                          textDirection: inputDirection,
                                          textAlign: BidiTextHelper.resolveInputAlign(
                                            isRtlUi: isRtlUi,
                                            inputDirection: inputDirection,
                                          ),
                                          keyboardType: TextInputType.text,
                                          textInputAction: TextInputAction.next,
                                          scrollPadding: const EdgeInsets.only(bottom: 120, top: 40),
                                          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
                                          style: ArabicTypography.bodyStyle(
                                            ctx,
                                            text: _emailController.text,
                                            color: const Color(0xFF1A1A1A),
                                            fontSize: 16,
                                          ),
                                          decoration: InputDecoration(
                                            hintText: l10n.translate('login_identifier_hint'),
                                            hintStyle: ArabicTypography.bodyStyle(
                                              ctx,
                                              color: Colors.grey.shade400,
                                            ),
                                            filled: true,
                                            fillColor: Colors.transparent,
                                            isDense: true,
                                            contentPadding: const EdgeInsets.symmetric(
                                              horizontal: 24,
                                              vertical: 20,
                                            ),
                                            border: OutlineInputBorder(
                                              borderRadius: BorderRadius.circular(9999),
                                              borderSide: BorderSide(color: Colors.grey.shade300, width: 1.5),
                                              gapPadding: 0,
                                            ),
                                            enabledBorder: OutlineInputBorder(
                                              borderRadius: BorderRadius.circular(9999),
                                              borderSide: BorderSide(color: Colors.grey.shade300, width: 1.5),
                                              gapPadding: 0,
                                            ),
                                            focusedBorder: OutlineInputBorder(
                                              borderRadius: BorderRadius.circular(9999),
                                              borderSide: const BorderSide(
                                                color: Color(0xFFFF2D78),
                                                width: 1.5,
                                              ),
                                              gapPadding: 0,
                                            ),
                                            errorBorder: OutlineInputBorder(
                                              borderRadius: BorderRadius.circular(9999),
                                              borderSide: const BorderSide(color: Colors.red, width: 1.5),
                                              gapPadding: 0,
                                            ),
                                            focusedErrorBorder: OutlineInputBorder(
                                              borderRadius: BorderRadius.circular(9999),
                                              borderSide: const BorderSide(color: Colors.red, width: 1.5),
                                              gapPadding: 0,
                                            ),
                                          ),
                                          validator: (value) {
                                            final trimmed = value?.trim() ?? '';
                                            if (trimmed.isEmpty) {
                                              return l10n.translate('login_identifier_required');
                                            }
                                            if (trimmed.contains('@')) {
                                              if (!trimmed.contains('.') || trimmed.startsWith('@') || trimmed.endsWith('@')) {
                                                return l10n.translate('login_identifier_invalid');
                                              }
                                            } else {
                                              final digits = trimmed.replaceAll(RegExp(r'\D'), '');
                                              if (digits.length < 7 && trimmed.length < 4) {
                                                return l10n.translate('login_identifier_invalid');
                                              }
                                            }
                                            return null;
                                          },
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 20),
                              // Password label + field
                              KeyedSubtree(
                                key: _passwordFieldKey,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsetsDirectional.only(start: 20, bottom: 8),
                                      child: Text(
                                        l10n.password,
                                        style: ArabicTypography.bodyStyle(
                                          context,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textSecondary.withValues(alpha: 0.5),
                                        ),
                                      ),
                                    ),
                                    TextFormField(
                                      controller: _passwordController,
                                      textDirection: TextDirection.ltr,
                                      textAlign: BidiTextHelper.resolveInputAlign(
                                        isRtlUi: ArabicTypography.isArabic(context),
                                        inputDirection: TextDirection.ltr,
                                      ),
                                      inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'\s'))],
                                      focusNode: _passwordFocusNode,
                                      obscureText: _obscurePassword,
                                      textInputAction: TextInputAction.done,
                                      scrollPadding: const EdgeInsets.only(bottom: 120, top: 40),
                                      onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
                                      onFieldSubmitted: (_) => _handleLogin(),
                                      style: ArabicTypography.bodyStyle(
                                        context,
                                        color: const Color(0xFF1A1A1A),
                                        fontSize: 16,
                                      ),
                                      decoration: InputDecoration(
                                        hintText: '••••••••',
                                        hintStyle: ArabicTypography.bodyStyle(
                                          context,
                                          color: Colors.grey.shade400,
                                        ),
                                        filled: true,
                                        fillColor: Colors.transparent,
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(
                                          horizontal: 24,
                                          vertical: 20,
                                        ),
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(9999),
                                          borderSide: BorderSide(color: Colors.grey.shade300, width: 1.5),
                                          gapPadding: 0,
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(9999),
                                          borderSide: BorderSide(color: Colors.grey.shade300, width: 1.5),
                                          gapPadding: 0,
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(9999),
                                          borderSide: const BorderSide(
                                            color: Color(0xFFFF2D78),
                                            width: 1.5,
                                          ),
                                          gapPadding: 0,
                                        ),
                                        errorBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(9999),
                                          borderSide: const BorderSide(color: Colors.red, width: 1.5),
                                          gapPadding: 0,
                                        ),
                                        focusedErrorBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(9999),
                                          borderSide: const BorderSide(color: Colors.red, width: 1.5),
                                          gapPadding: 0,
                                        ),
                                        suffixIcon: Padding(
                                          padding: const EdgeInsets.only(right: 8),
                                          child: IconButton(
                                            icon: Icon(
                                              _obscurePassword
                                                  ? Icons.visibility_off_outlined
                                                  : Icons.visibility_outlined,
                                              color: AppColors.textSecondary,
                                            ),
                                            onPressed: () {
                                              setState(() {
                                                _obscurePassword = !_obscurePassword;
                                              });
                                            },
                                          ),
                                        ),
                                      ),
                                      validator: (value) {
                                        if (value == null || value.isEmpty) {
                                          return l10n.translate('password_required');
                                        }
                                        return null;
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              // Forgot password
                              Align(
                                alignment: Alignment.centerRight,
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: TextButton(
                                    onPressed: () {
                                      FocusScope.of(context).unfocus();
                                      _showForgotPasswordDialog(context);
                                    },
                                    style: TextButton.styleFrom(
                                      padding: EdgeInsets.zero,
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: Text(
                                      l10n.translate('forgot_password_q'),
                                      style: ArabicTypography.bodyStyle(
                                        context,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        letterSpacing: 0.02,
                                        color: AppColors.textSecondary.withValues(alpha: 0.6),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (_hasPendingReset) ...[
                                const SizedBox(height: 10),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.hourglass_top_rounded,
                                        size: 18,
                                        color: Color(0xFFFF2D78),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          l10n.translate('reset_pending_banner'),
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF334155),
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        onPressed: _isCheckingResetStatus
                                            ? null
                                            : () => _checkPendingResetStatus(
                                                  userTriggered: true,
                                                ),
                                        tooltip: l10n.translate('check_status_btn'),
                                        icon: Stack(
                                          alignment: Alignment.center,
                                          children: [
                                            if (_isManualResetRefreshing)
                                              SizedBox(
                                                key: const ValueKey(
                                                  'pending_reset_reload_spinner',
                                                ),
                                                width: 28,
                                                height: 28,
                                                child: CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                  valueColor:
                                                      AlwaysStoppedAnimation<
                                                        Color
                                                      >(
                                                        const Color(0xFFFF2D78)
                                                            .withValues(
                                                              alpha: 0.78,
                                                            ),
                                                      ),
                                                ),
                                              ),
                                            RotationTransition(
                                              turns: _reloadSpinController,
                                              child: const Icon(
                                                Icons.refresh_rounded,
                                                size: 20,
                                                color: Color(0xFFFF2D78),
                                              ),
                                            ),
                                          ],
                                        ),
                                        padding: const EdgeInsets.all(6),
                                        constraints: const BoxConstraints(
                                          minWidth: 32,
                                          minHeight: 32,
                                        ),
                                        splashRadius: 18,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(height: 32),
                              // Error messages
                              if (authState.accessDenied) ...[
                                Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: Colors.orange.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: Colors.orange.shade300),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            Icons.warning_amber_rounded,
                                            color: Colors.orange.shade700,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              l10n.translate('access_denied'),
                                              style: TextStyle(
                                                color: Colors.orange.shade700,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        authState.errorMessage ??
                                            l10n.translate('access_denied_student_only'),
                                        style: TextStyle(color: Colors.orange.shade800),
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        l10n.translate('access_denied_admin_dashboard'),
                                        style: TextStyle(
                                          color: Colors.orange.shade600,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 16),
                              ] else if (authState.errorMessage != null) ...[
                                Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: AppColors.error.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.error_outline, color: AppColors.error),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          _formatLoginError(authState.errorMessage!, l10n),
                                          style: ArabicTypography.bodyStyle(
                                            context,
                                            color: AppColors.error,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 16),
                              ],
                              // Login button
                              BouncingWrapper(
                                shrinkScale: 0.94,
                                overshootScale: 1.04,
                                delayNavigation: false,
                                onTap: authState.isLoading
                                    ? null
                                    : () {
                                        FocusScope.of(context).unfocus();
                                        _handleLogin();
                                      },
                                child: SizedBox(
                                  width: double.infinity,
                                  height: 60,
                                  child: ElevatedButton(
                                    onPressed: authState.isLoading
                                        ? null
                                        : () {
                                            FocusScope.of(context).unfocus();
                                            _handleLogin();
                                          },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFFFF2D78),
                                      foregroundColor: Colors.white,
                                      elevation: 0,
                                      shadowColor: const Color(0xFFFF2D78).withValues(alpha: 0.4),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(9999),
                                      ),
                                      padding: EdgeInsets.zero,
                                    ),
                                    child: AnimatedContainer(
                                      duration: const Duration(milliseconds: 300),
                                      child: authState.isLoading
                                          ? const IosLoader(size: 24, color: Colors.white)
                                          : Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                Text(
                                                  l10n.signIn,
                                                  style: ArabicTypography.buttonStyle(
                                                    context,
                                                    fontSize: 20,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ],
                                            ),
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
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SetNewPasswordDialog extends StatefulWidget {
  const _SetNewPasswordDialog({
    required this.email,
    required this.l10n,
  });

  final String email;
  final AppLocalizations l10n;

  @override
  State<_SetNewPasswordDialog> createState() => _SetNewPasswordDialogState();
}

class _SetNewPasswordDialogState extends State<_SetNewPasswordDialog> {
  final _newPasswordCtrl = TextEditingController();
  final _confirmPasswordCtrl = TextEditingController();
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  String? _inlineError;

  @override
  void dispose() {
    _newPasswordCtrl.dispose();
    _confirmPasswordCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusScope.of(context).unfocus(),
      child: AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(36),
        ),
        titlePadding: const EdgeInsets.fromLTRB(26, 26, 26, 0),
        contentPadding: const EdgeInsets.fromLTRB(26, 16, 26, 18),
        actionsPadding: const EdgeInsets.fromLTRB(26, 0, 26, 22),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.lock_open_rounded,
                color: Color(0xFF10B981),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                l10n.translate('reset_approved_title'),
                style: const TextStyle(
                  color: Color(0xFF1E293B),
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.translate('reset_approved_desc'),
                style: TextStyle(color: Colors.grey.shade600, fontSize: 13.5),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _newPasswordCtrl,
                obscureText: _obscureNew,
                textDirection: TextDirection.ltr,
                textAlign: BidiTextHelper.resolveInputAlign(
                  isRtlUi: ArabicTypography.isArabic(context),
                  inputDirection: TextDirection.ltr,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.deny(RegExp(r'\s')),
                ],
                style: const TextStyle(color: Color(0xFF1A1A1A), fontSize: 15),
                decoration: InputDecoration(
                  labelText: l10n.translate('new_password'),
                  prefixIcon: const Icon(
                    Icons.vpn_key_outlined,
                    color: Color(0xFFFF2D78),
                  ),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureNew
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      color: Colors.grey.shade500,
                    ),
                    onPressed: () =>
                        setState(() => _obscureNew = !_obscureNew),
                  ),
                  filled: true,
                  fillColor: Colors.transparent,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9999),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9999),
                    borderSide: BorderSide(
                      color: Colors.grey.shade300,
                      width: 1.5,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9999),
                    borderSide: const BorderSide(
                      color: Color(0xFFFF2D78),
                      width: 1.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _confirmPasswordCtrl,
                obscureText: _obscureConfirm,
                textDirection: TextDirection.ltr,
                textAlign: BidiTextHelper.resolveInputAlign(
                  isRtlUi: ArabicTypography.isArabic(context),
                  inputDirection: TextDirection.ltr,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.deny(RegExp(r'\s')),
                ],
                style: const TextStyle(color: Color(0xFF1A1A1A), fontSize: 15),
                decoration: InputDecoration(
                  labelText: l10n.translate('confirm_new_password'),
                  prefixIcon: const Icon(
                    Icons.check_circle_outline_rounded,
                    color: Color(0xFFFF2D78),
                  ),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureConfirm
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      color: Colors.grey.shade500,
                    ),
                    onPressed: () =>
                        setState(() => _obscureConfirm = !_obscureConfirm),
                  ),
                  filled: true,
                  fillColor: Colors.transparent,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9999),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9999),
                    borderSide: BorderSide(
                      color: Colors.grey.shade300,
                      width: 1.5,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9999),
                    borderSide: const BorderSide(
                      color: Color(0xFFFF2D78),
                      width: 1.5,
                    ),
                  ),
                ),
              ),
              if (_inlineError != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _inlineError!,
                    style: TextStyle(
                      color: Colors.red.shade700,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF64748B),
            ),
            child: Text(l10n.cancel),
          ),
          ElevatedButton(
            onPressed: () {
              final newPwd = _newPasswordCtrl.text;
              final confirmPwd = _confirmPasswordCtrl.text;

              if (newPwd.length < 8) {
                setState(() => _inlineError = l10n.translate('password_min_8'));
                return;
              }
              if (newPwd != confirmPwd) {
                setState(
                  () => _inlineError = l10n.translate('passwords_mismatch'),
                );
                return;
              }

              Navigator.of(context).pop(newPwd);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFF2D78),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9999),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: 24,
                vertical: 13,
              ),
            ),
            child: Text(
              l10n.translate('confirm_password_btn'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _ForgotPasswordDialog extends StatefulWidget {
  const _ForgotPasswordDialog({
    required this.l10n,
    required this.onSubmit,
  });

  final AppLocalizations l10n;
  final Future<void> Function(String identifier) onSubmit;

  @override
  State<_ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends State<_ForgotPasswordDialog> {
  final _emailController = TextEditingController();
  String? _inlineError;
  bool _isSubmitting = false;

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit() async {
    if (_isSubmitting) return;
    final l10n = widget.l10n;
    final identifier = _emailController.text.trim();

    if (identifier.isEmpty) {
      setState(() => _inlineError = l10n.translate('login_identifier_required'));
      return;
    }

    final isFormalEmail = RegExp(
      r'^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$',
    ).hasMatch(identifier);
    final digits = identifier.replaceAll(RegExp(r'\D'), '');
    final isValidPhone = !isFormalEmail &&
        RegExp(r'^[\d\s+\-().]+$').hasMatch(identifier) &&
        digits.length >= 7 &&
        digits.length <= 15;

    if (!isFormalEmail && !isValidPhone) {
      setState(
        () => _inlineError = identifier.contains('@')
            ? l10n.translate('email_invalid')
            : l10n.translate('login_identifier_invalid'),
      );
      return;
    }

    setState(() {
      _isSubmitting = true;
      _inlineError = null;
    });

    try {
      await widget.onSubmit(identifier);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      final lower = e.toString().toLowerCase();
      String errorText;
      if (lower.contains('invalid_format') || lower.contains('invalid_input')) {
        errorText = identifier.contains('@')
            ? l10n.translate('email_invalid')
            : l10n.translate('login_identifier_invalid');
      } else {
        errorText = e.toString().replaceFirst('Exception: ', '');
      }
      setState(() {
        _isSubmitting = false;
        _inlineError = errorText;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    final hasError = _inlineError != null;
    final borderColor = hasError ? Colors.red.shade400 : Colors.grey.shade300;
    final focusColor = hasError ? Colors.red.shade500 : const Color(0xFFFF2D78);

    return PopScope(
      canPop: !_isSubmitting,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusScope.of(context).unfocus(),
        child: AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(44),
          ),
          titlePadding: const EdgeInsets.fromLTRB(28, 28, 28, 0),
          contentPadding: const EdgeInsets.fromLTRB(28, 16, 28, 20),
          actionsPadding: const EdgeInsets.fromLTRB(28, 0, 28, 24),
          title: Row(
            children: [
              const Icon(Icons.lock_reset, color: Color(0xFFFF2D78)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l10n.translate('forgot_password_title'),
                  style: const TextStyle(
                    color: Colors.black87,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.translate('forgot_password_email_or_code'),
                  style: TextStyle(color: Colors.grey.shade600),
                ),
                const SizedBox(height: 16),
                DynamicBidiDirectionBuilder(
                  controller: _emailController,
                  emptyFallback: ArabicTypography.isArabic(context)
                      ? TextDirection.rtl
                      : TextDirection.ltr,
                  builder: (ctx, inputDirection) => TextField(
                    controller: _emailController,
                    enabled: !_isSubmitting,
                    textDirection: inputDirection,
                    textAlign: BidiTextHelper.resolveInputAlign(
                      isRtlUi: ArabicTypography.isArabic(ctx),
                      inputDirection: inputDirection,
                    ),
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _handleSubmit(),
                    onChanged: (_) {
                      if (_inlineError != null) {
                        setState(() => _inlineError = null);
                      }
                    },
                    onTapOutside: (_) => FocusScope.of(context).unfocus(),
                    style: const TextStyle(color: Color(0xFF1A1A1A), fontSize: 16),
                  decoration: InputDecoration(
                    hintText: l10n.translate('forgot_password_identifier_hint'),
                    hintStyle: TextStyle(color: Colors.grey.shade400),
                    prefixIcon: const Icon(
                      Icons.badge_outlined,
                      color: Color(0xFFFF2D78),
                    ),
                    filled: true,
                    fillColor: Colors.transparent,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 16,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(9999),
                      borderSide: BorderSide(color: borderColor, width: 1.5),
                      gapPadding: 0,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(9999),
                      borderSide: BorderSide(color: borderColor, width: 1.5),
                      gapPadding: 0,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(9999),
                      borderSide: BorderSide(color: focusColor, width: 1.5),
                      gapPadding: 0,
                    ),
                  ),
                ),
                ),
                if (_inlineError != null) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 10),
                    child: Text(
                      _inlineError!,
                      style: TextStyle(
                        color: Colors.red.shade600,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(false),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFFF2D78),
              ),
              child: Text(l10n.cancel),
            ),
            ElevatedButton(
              onPressed: _isSubmitting ? null : _handleSubmit,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFF2D78),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9999),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              ),
              child: _isSubmitting
                  ? const IosLoader(size: 18, color: Colors.white)
                  : Text(l10n.translate('btn_send_request')),
            ),
          ],
        ),
      ),
    );
  }
}
