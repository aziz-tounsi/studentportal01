import 'package:flutter/material.dart';

/// Bidirectional text helper for Arabic UI inputs.
///
/// Under UAX #9, typing Latin letters + punctuation/symbols (`.`, `-`, `@`, `!`, `/`)
/// inside an RTL `TextField` causes trailing neutral symbols to jump to the left
/// edge of the Latin text. Meanwhile, Latin-first fields (login email/password/codes)
/// inside an Arabic RTL UI must still align the cursor & text on the RIGHT so Arabic
/// users begin typing on the right side without symbols jumping to the opposite side!
class BidiTextHelper {
  BidiTextHelper._();

  static final RegExp _arabicRegex = RegExp(
    r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]',
  );
  static final RegExp _latinOrDigitRegex = RegExp(
    r'[A-Za-z0-9\u00C0-\u024F]',
  );

  /// Returns `TextDirection.ltr` when the text's first strong character is Latin
  /// or digit, `TextDirection.rtl` when Arabic comes first, and [emptyFallback]
  /// when empty or neutral-only.
  static TextDirection resolveInputDirection(
    String text, {
    TextDirection emptyFallback = TextDirection.rtl,
  }) {
    for (int i = 0; i < text.length; i++) {
      final ch = text[i];
      if (_arabicRegex.hasMatch(ch)) {
        return TextDirection.rtl;
      }
      if (_latinOrDigitRegex.hasMatch(ch)) {
        return TextDirection.ltr;
      }
    }
    return emptyFallback;
  }

  /// Resolves `TextAlign` so inputs in Arabic/RTL UI stay anchored on the RIGHT
  /// (where Arabic users expect their cursor to start), while Latin/French/English
  /// UI uses `TextAlign.start`.
  ///
  /// Combining `textDirection: TextDirection.ltr` + `textAlign: TextAlign.right`
  /// for Latin/digit/email/password strings inside Arabic UI keeps the cursor on the
  /// RIGHT edge AND keeps trailing symbols (`.`, `@`, `-`, `!`, `/`) and digits
  /// right next to the typed characters instead of jumping to the opposite side.
  static TextAlign resolveInputAlign({
    required bool isRtlUi,
    TextDirection? inputDirection,
  }) {
    if (isRtlUi) return TextAlign.right;
    if (inputDirection == TextDirection.rtl) return TextAlign.right;
    return TextAlign.start;
  }

  /// Convenience resolver returning both the paragraph direction (which keeps symbols
  /// & numbers glued to Latin runs) and cursor/text alignment (which stays right-aligned
  /// in Arabic UI).
  static ({TextDirection direction, TextAlign align}) resolveInputBidi(
    String text, {
    required bool isRtlUi,
    bool forceLtrParagraph = false,
  }) {
    if (forceLtrParagraph) {
      return (
        direction: TextDirection.ltr,
        align: isRtlUi ? TextAlign.right : TextAlign.start,
      );
    }
    final dir = resolveInputDirection(
      text,
      emptyFallback: isRtlUi ? TextDirection.rtl : TextDirection.ltr,
    );
    return (
      direction: dir,
      align: resolveInputAlign(isRtlUi: isRtlUi, inputDirection: dir),
    );
  }

  /// Wraps a Latin/numeric token (phone, student code, email, time range) with
  /// LRM markers when needed so digits/symbols never reorder inside RTL labels.
  static String isolateLtr(String value) {
    if (value.isEmpty) return value;
    return '\u200E$value\u200E';
  }
}

/// Rebuilds its child whenever [controller.text] crosses between Arabic and
/// Latin/numeric runs so `TextField.textDirection` updates dynamically as the user types.
class DynamicBidiDirectionBuilder extends StatelessWidget {
  final TextEditingController controller;
  final TextDirection? emptyFallback;
  final Widget Function(BuildContext context, TextDirection textDirection) builder;

  const DynamicBidiDirectionBuilder({
    super.key,
    required this.controller,
    this.emptyFallback,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    final localeCode = Localizations.maybeLocaleOf(context)?.languageCode;
    final ambientIsRtl =
        localeCode == 'ar' || Directionality.of(context) == TextDirection.rtl;
    final effectiveFallback =
        emptyFallback ?? (ambientIsRtl ? TextDirection.rtl : TextDirection.ltr);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (ctx, value, _) {
        final dir = BidiTextHelper.resolveInputDirection(
          value.text,
          emptyFallback: effectiveFallback,
        );
        return builder(ctx, dir);
      },
    );
  }
}
