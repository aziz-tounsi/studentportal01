import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

enum FeedbackPillType {
  success,
  error,
  warning,
  info,
  processing,
  undo,
}

class FeedbackPill {
  static OverlayEntry? _activeEntry;
  static Timer? _dismissTimer;
  static Object? _activeToken;

  static void _removeActiveOverlay() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    _activeToken = null;
    try {
      _activeEntry?.remove();
    } catch (_) {}
    _activeEntry = null;
  }

  static void _onWidgetDisposed(Object token) {
    if (identical(_activeToken, token)) {
      _dismissTimer?.cancel();
      _dismissTimer = null;
      _activeToken = null;
      _activeEntry = null;
    }
  }

  static _PillAppearance _appearanceFor(FeedbackPillType type) {
    switch (type) {
      case FeedbackPillType.success:
        return const _PillAppearance(
          leading: Icon(
            Icons.check_circle_rounded,
            color: Color(0xFF34D399),
            size: 18,
          ),
        );
      case FeedbackPillType.error:
        return const _PillAppearance(
          leading: Icon(
            Icons.error_rounded,
            color: Color(0xFFF87171),
            size: 18,
          ),
        );
      case FeedbackPillType.warning:
        return const _PillAppearance(
          leading: Icon(
            Icons.warning_amber_rounded,
            color: Color(0xFFFBBF24),
            size: 18,
          ),
        );
      case FeedbackPillType.processing:
        return const _PillAppearance(
          leading: SizedBox(
            width: 16,
            height: 16,
            child: CupertinoActivityIndicator(radius: 8, color: Colors.white),
          ),
        );
      case FeedbackPillType.undo:
        return const _PillAppearance(
          leading: Icon(
            Icons.undo_rounded,
            color: Color(0xFFA78BFA),
            size: 18,
          ),
        );
      case FeedbackPillType.info:
        return const _PillAppearance(
          leading: Icon(
            Icons.info_rounded,
            color: Color(0xFF60A5FA),
            size: 18,
          ),
        );
    }
  }

  static void show(
    BuildContext context, {
    required String message,
    FeedbackPillType type = FeedbackPillType.info,
    Duration duration = const Duration(seconds: 3),
    VoidCallback? onAction,
    String actionLabel = 'Annuler',
    OverlayState? overlayState,
  }) {
    if (!context.mounted) return;

    hide(context);

    final appearance = _appearanceFor(type);
    final double targetWidth =
        (message.length * 7.6 + (onAction != null ? 150 : 96)).clamp(
          280.0,
          560.0,
        );

    final overlay =
        overlayState ??
        Overlay.maybeOf(context, rootOverlay: true) ??
        Navigator.maybeOf(context, rootNavigator: true)?.overlay;
    if (overlay != null && overlay.mounted) {
      final token = Object();
      final entry = OverlayEntry(
        builder: (overlayCtx) => Positioned(
          left: 16,
          right: 16,
          bottom: 24,
          child: SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Material(
                type: MaterialType.transparency,
                child: _AnimatedOverlayPill(
                  token: token,
                  width: targetWidth,
                  leadingWidget: appearance.leading,
                  message: message,
                  actionLabel: actionLabel,
                  onAction: onAction == null
                      ? null
                      : () {
                          _removeActiveOverlay();
                          onAction();
                        },
                  onDismiss: _removeActiveOverlay,
                ),
              ),
            ),
          ),
        ),
      );
      _activeToken = token;
      _activeEntry = entry;
      overlay.insert(entry);
      _dismissTimer = Timer(duration, _removeActiveOverlay);
      return;
    }

    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        width: targetWidth,
        elevation: 8,
        backgroundColor: const Color(0xFF0F172A),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        duration: duration,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(100),
          side: BorderSide(
            color: Colors.white.withValues(alpha: 0.12),
            width: 1,
          ),
        ),
        content: _buildPillRow(
          leadingWidget: appearance.leading,
          message: message,
          onAction: onAction == null
              ? null
              : () {
                  messenger.hideCurrentSnackBar();
                  onAction();
                },
          actionLabel: actionLabel,
        ),
      ),
    );
  }

  static Widget _buildPillRow({
    required Widget leadingWidget,
    required String message,
    VoidCallback? onAction,
    String actionLabel = 'Annuler',
    VoidCallback? onDismiss,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        leadingWidget,
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            message,
            style: GoogleFonts.plusJakartaSans(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w500,
              letterSpacing: -0.1,
              height: 1.35,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (onAction != null) ...[
          const SizedBox(width: 8),
          InkWell(
            onTap: onAction,
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                actionLabel,
                style: GoogleFonts.plusJakartaSans(
                  color: const Color(0xFFA78BFA),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
        if (onDismiss != null) ...[
          const SizedBox(width: 6),
          InkWell(
            onTap: onDismiss,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Icon(
                Icons.close_rounded,
                size: 15,
                color: Colors.white.withValues(alpha: 0.65),
              ),
            ),
          ),
        ],
      ],
    );
  }

  static void showSuccess(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 3),
  }) {
    show(
      context,
      message: message,
      type: FeedbackPillType.success,
      duration: duration,
    );
  }

  static void showError(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 5),
  }) {
    show(
      context,
      message: message,
      type: FeedbackPillType.error,
      duration: duration,
    );
  }

  static void showWarning(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 4),
  }) {
    show(
      context,
      message: message,
      type: FeedbackPillType.warning,
      duration: duration,
    );
  }

  static void showProcessing(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 15),
  }) {
    show(
      context,
      message: message,
      type: FeedbackPillType.processing,
      duration: duration,
    );
  }

  static void showInfo(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 3),
  }) {
    show(
      context,
      message: message,
      type: FeedbackPillType.info,
      duration: duration,
    );
  }

  static void showUndo(
    BuildContext context, {
    required String message,
    VoidCallback? onUndo,
    String actionLabel = 'Annuler',
  }) {
    show(
      context,
      message: message,
      type: FeedbackPillType.undo,
      onAction: onUndo,
      actionLabel: actionLabel,
    );
  }

  static void hide([BuildContext? context]) {
    _removeActiveOverlay();
    if (context == null) return;
    try {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    } catch (_) {}
  }
}

class _PillAppearance {
  final Widget leading;
  const _PillAppearance({required this.leading});
}

class _AnimatedOverlayPill extends StatefulWidget {
  final Object token;
  final double width;
  final Widget leadingWidget;
  final String message;
  final VoidCallback? onAction;
  final String actionLabel;
  final VoidCallback onDismiss;

  const _AnimatedOverlayPill({
    required this.token,
    required this.width,
    required this.leadingWidget,
    required this.message,
    required this.actionLabel,
    required this.onDismiss,
    this.onAction,
  });

  @override
  State<_AnimatedOverlayPill> createState() => _AnimatedOverlayPillState();
}

class _AnimatedOverlayPillState extends State<_AnimatedOverlayPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.35),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));
    _ctrl.forward();
  }

  @override
  void dispose() {
    FeedbackPill._onWidgetDisposed(widget.token);
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _slide,
        child: Dismissible(
          key: UniqueKey(),
          direction: DismissDirection.down,
          onDismissed: (_) => widget.onDismiss(),
          child: Container(
            constraints: BoxConstraints(maxWidth: widget.width, minWidth: 260),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(100),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.14),
                width: 1,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x400F172A),
                  blurRadius: 24,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            child: FeedbackPill._buildPillRow(
              leadingWidget: widget.leadingWidget,
              message: widget.message,
              onAction: widget.onAction,
              actionLabel: widget.actionLabel,
              onDismiss: widget.onDismiss,
            ),
          ),
        ),
      ),
    );
  }
}
