import 'package:flutter/material.dart';

/// Offline-safe typographic hierarchy pairing system serif for long-form
/// reading with clean sans-serif for navigation and controls.
abstract final class AppTypography {
  static const String uiFontFamily = 'sans-serif';
  static const List<String> uiFontFallback = <String>['Roboto', 'sans-serif'];

  static const String readingFontFamily = 'serif';
  static const List<String> readingFontFallback = <String>[
    'Georgia',
    'Noto Serif',
    'serif',
  ];

  static TextTheme buildTextTheme({
    required Color primaryColor,
    required Color secondaryColor,
  }) {
    return TextTheme(
      displaySmall: TextStyle(
        fontFamily: readingFontFamily,
        fontFamilyFallback: readingFontFallback,
        fontSize: 30,
        fontWeight: FontWeight.w600,
        height: 1.2,
        letterSpacing: -0.4,
        color: primaryColor,
      ),
      headlineMedium: TextStyle(
        fontFamily: readingFontFamily,
        fontFamilyFallback: readingFontFallback,
        fontSize: 24,
        fontWeight: FontWeight.w600,
        height: 1.25,
        letterSpacing: -0.2,
        color: primaryColor,
      ),
      headlineSmall: TextStyle(
        fontFamily: uiFontFamily,
        fontFamilyFallback: uiFontFallback,
        fontSize: 20,
        fontWeight: FontWeight.w600,
        height: 1.3,
        letterSpacing: -0.1,
        color: primaryColor,
      ),
      titleLarge: TextStyle(
        fontFamily: uiFontFamily,
        fontFamilyFallback: uiFontFallback,
        fontSize: 18,
        fontWeight: FontWeight.w600,
        height: 1.3,
        color: primaryColor,
      ),
      titleMedium: TextStyle(
        fontFamily: uiFontFamily,
        fontFamilyFallback: uiFontFallback,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        height: 1.35,
        color: primaryColor,
      ),
      titleSmall: TextStyle(
        fontFamily: uiFontFamily,
        fontFamilyFallback: uiFontFallback,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1.35,
        color: primaryColor,
      ),
      bodyLarge: TextStyle(
        fontFamily: uiFontFamily,
        fontFamilyFallback: uiFontFallback,
        fontSize: 16,
        fontWeight: FontWeight.w400,
        height: 1.5,
        color: primaryColor,
      ),
      bodyMedium: TextStyle(
        fontFamily: uiFontFamily,
        fontFamilyFallback: uiFontFallback,
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.5,
        color: secondaryColor,
      ),
      bodySmall: TextStyle(
        fontFamily: uiFontFamily,
        fontFamilyFallback: uiFontFallback,
        fontSize: 12,
        fontWeight: FontWeight.w400,
        height: 1.4,
        color: secondaryColor,
      ),
      labelLarge: TextStyle(
        fontFamily: uiFontFamily,
        fontFamilyFallback: uiFontFallback,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.1,
        color: primaryColor,
      ),
      labelMedium: TextStyle(
        fontFamily: uiFontFamily,
        fontFamilyFallback: uiFontFallback,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.2,
        color: secondaryColor,
      ),
      labelSmall: TextStyle(
        fontFamily: uiFontFamily,
        fontFamilyFallback: uiFontFallback,
        fontSize: 11,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.3,
        color: secondaryColor,
      ),
    );
  }

  /// Long-form reading prose style tuned for comfortable line spacing.
  static TextStyle readingBody({
    required double fontSize,
    required Color color,
    double height = 1.68,
    FontWeight fontWeight = FontWeight.w400,
  }) {
    return TextStyle(
      fontFamily: readingFontFamily,
      fontFamilyFallback: readingFontFallback,
      fontSize: fontSize,
      height: height,
      fontWeight: fontWeight,
      letterSpacing: 0.1,
      color: color,
    );
  }
}
