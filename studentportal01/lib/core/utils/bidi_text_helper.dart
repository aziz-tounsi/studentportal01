import 'package:flutter/material.dart';

/// Bidirectional text helper for Arabic UI inputs.
///
/// Under UAX #9, typing Latin letters + punctuation/symbols (`.`, `-`, `@`, `!`, `/`)
/// inside an RTL `TextField` causes trailing neutral symbols to jump to the left
/// edge of the Latin text. Resolving the paragraph direction from the text's first
/// strong directional character keeps Latin text & symbols in natural LTR order
/// while preserving RTL for Arabic text.
class BidiTextHelper {
  BidiTextHelper._();

  static final RegExp _arabicRegex = RegExp(r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF]');
  static final RegExp _latinOrDigitRegex = RegExp(r'[A-Za-z0-9]');

  /// Returns `TextDirection.ltr` when the text begins with Latin letters or digits
  /// (or contains Latin letters before Arabic letters), `TextDirection.rtl` when
  /// Arabic comes first, and [emptyFallback] when no strong character is present.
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
  final TextDirection emptyFallback;
  final Widget Function(BuildContext context, TextDirection textDirection) builder;

  const DynamicBidiDirectionBuilder({
    super.key,
    required this.controller,
    this.emptyFallback = TextDirection.rtl,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    final ambient = Directionality.of(context);
    final effectiveFallback =
        ambient == TextDirection.rtl ? emptyFallback : TextDirection.ltr;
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
