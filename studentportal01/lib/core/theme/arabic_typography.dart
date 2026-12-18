import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Arabic Typography System
/// Strictly adheres to Cairo for Headers/Subtitles and Tajawal for Body/Interface
class ArabicTypography {
  // --- HEADERS & TITLES (CAIRO) ---

  /// Main Screen Headers: Cairo Bold (700) or Cairo Black (900)
  static TextStyle screenHeader({
    double fontSize = 26,
    FontWeight fontWeight = FontWeight.w900,
    Color? color,
    double? height,
    double letterSpacing = -0.5,
  }) =>
      GoogleFonts.cairo(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
        letterSpacing: letterSpacing,
      );

  /// Main Section / Dialog Titles: Cairo Bold (700)
  static TextStyle mainTitle({
    double fontSize = 20,
    FontWeight fontWeight = FontWeight.w700,
    Color? color,
    double? height,
    double letterSpacing = -0.3,
  }) =>
      GoogleFonts.cairo(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
        letterSpacing: letterSpacing,
      );

  /// Section Headers / Card Titles: Cairo SemiBold (600) or Cairo Bold (700)
  static TextStyle sectionHeader({
    double fontSize = 17,
    FontWeight fontWeight = FontWeight.w700,
    Color? color,
    double? height,
    double letterSpacing = -0.2,
  }) =>
      GoogleFonts.cairo(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
        letterSpacing: letterSpacing,
      );

  /// Card Titles / Module Subtitles: Cairo SemiBold (600)
  static TextStyle cardTitle({
    double fontSize = 15,
    FontWeight fontWeight = FontWeight.w600,
    Color? color,
    double? height,
  }) =>
      GoogleFonts.cairo(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
      );

  /// Subtitles: Cairo SemiBold (600)
  static TextStyle subtitle({
    double fontSize = 13.5,
    FontWeight fontWeight = FontWeight.w600,
    Color? color,
    double? height,
  }) =>
      GoogleFonts.cairo(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
      );

  // --- BODY & INTERFACE TEXT (TAJAWAL) ---

  /// Body Text / Descriptions: Tajawal Regular (400)
  static TextStyle body({
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w400,
    Color? color,
    double height = 1.5,
  }) =>
      GoogleFonts.tajawal(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
      );

  /// Secondary Body / Light descriptions: Tajawal Light (300)
  static TextStyle bodyLight({
    double fontSize = 13,
    FontWeight fontWeight = FontWeight.w300,
    Color? color,
    double height = 1.45,
  }) =>
      GoogleFonts.tajawal(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
      );

  /// Input Placeholders / Form Labels: Tajawal Regular (400)
  static TextStyle formLabel({
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w400,
    Color? color,
  }) =>
      GoogleFonts.tajawal(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
      );

  /// Buttons / Action Text: Tajawal Medium (500) or Tajawal Bold (700)
  static TextStyle button({
    double fontSize = 15,
    FontWeight fontWeight = FontWeight.w700,
    Color? color,
    double letterSpacing = 0.2,
  }) =>
      GoogleFonts.tajawal(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        letterSpacing: letterSpacing,
      );

  /// Secondary Action / Text Button: Tajawal Medium (500)
  static TextStyle actionText({
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
  }) =>
      GoogleFonts.tajawal(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
      );

  /// Alerts & Snackbars: Tajawal Regular (400)
  static TextStyle alert({
    double fontSize = 13.5,
    FontWeight fontWeight = FontWeight.w400,
    Color? color,
    double height = 1.4,
  }) =>
      GoogleFonts.tajawal(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
      );

  /// List Items / Table cells: Tajawal Regular (400)
  static TextStyle listItem({
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w400,
    Color? color,
    double height = 1.4,
  }) =>
      GoogleFonts.tajawal(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
      );

  // --- LOCALE & CONTENT-AWARE CONVENIENCE HELPERS ---

  static final RegExp _arabicCharsRegex = RegExp(
    r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]',
  );

  /// Check if current locale is Arabic
  static bool isArabic(BuildContext context) {
    return Localizations.localeOf(context).languageCode == 'ar';
  }

  /// Check if a string contains Arabic characters (regardless of UI locale).
  static bool containsArabic(String? text) {
    return text != null && text.isNotEmpty && _arabicCharsRegex.hasMatch(text);
  }

  /// True when either the active UI locale is Arabic or the rendered text contains Arabic.
  static bool shouldUseArabicFont(BuildContext context, {String? text}) {
    return isArabic(context) || containsArabic(text);
  }

  /// Adaptive Screen Header / Main Title:
  /// Uses Cairo Bold (700) / Black (900) when Arabic locale or Arabic text, standard font otherwise.
  static TextStyle headerStyle(
    BuildContext context, {
    String? text,
    double fontSize = 24,
    FontWeight fontWeight = FontWeight.w900,
    Color? color,
    double? height,
    double letterSpacing = -0.6,
  }) {
    if (shouldUseArabicFont(context, text: text)) {
      return GoogleFonts.cairo(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
        letterSpacing: isArabic(context) ? letterSpacing : 0,
      );
    }
    return TextStyle(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  /// Adaptive Subtitle / Section Header / Card Title:
  /// Uses Cairo SemiBold (600) / Bold (700) when Arabic locale or Arabic text, standard font otherwise.
  static TextStyle subtitleStyle(
    BuildContext context, {
    String? text,
    double fontSize = 13.5,
    FontWeight fontWeight = FontWeight.w600,
    Color? color,
    double? height,
    double? letterSpacing,
  }) {
    if (shouldUseArabicFont(context, text: text)) {
      return GoogleFonts.cairo(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
        letterSpacing: isArabic(context) ? letterSpacing : null,
      );
    }
    return TextStyle(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  /// Adaptive Body / Description / List Item / Table Cell:
  /// Uses Tajawal Regular (400) / Light (300) when Arabic locale or Arabic text.
  static TextStyle bodyStyle(
    BuildContext context, {
    String? text,
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w400,
    Color? color,
    double height = 1.45,
    double? letterSpacing,
  }) {
    if (shouldUseArabicFont(context, text: text)) {
      return GoogleFonts.tajawal(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
        letterSpacing: isArabic(context) ? letterSpacing : null,
      );
    }
    return TextStyle(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  /// Adaptive Button / Action Text:
  /// Uses Tajawal Medium (500) / Bold (700) when Arabic locale or Arabic text.
  static TextStyle buttonStyle(
    BuildContext context, {
    String? text,
    double fontSize = 15,
    FontWeight fontWeight = FontWeight.w700,
    Color? color,
    double letterSpacing = 0.2,
  }) {
    if (shouldUseArabicFont(context, text: text)) {
      return GoogleFonts.tajawal(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        letterSpacing: isArabic(context) ? letterSpacing : 0,
      );
    }
    return TextStyle(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
    );
  }

  /// Converts any Eastern Arabic (Indic) numerals (٠١٢٣٤٥٦٧٨٩) to standard Latin numerals (0123456789).
  /// In Tunisia and North Africa, Latin numerals are standard in all contexts.
  static String toLatinDigits(String input) {
    const eastern = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
    const latin = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9'];
    var result = input;
    for (var i = 0; i < 10; i++) {
      result = result.replaceAll(eastern[i], latin[i]);
    }
    return result;
  }
}
