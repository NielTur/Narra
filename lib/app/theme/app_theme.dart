import 'package:flutter/material.dart';
import 'package:narra/app/theme/app_colors.dart';
import 'package:narra/app/theme/app_typography.dart';
import 'package:narra/features/settings/domain/user_settings.dart';

/// ThemeExtension providing Reader canvas colors for Dark, Light, and Sepia
/// reading modes independently from global app chrome.
@immutable
class ReaderColors extends ThemeExtension<ReaderColors> {
  const ReaderColors({
    required this.canvasBackground,
    required this.surfaceBackground,
    required this.primaryText,
    required this.secondaryText,
    required this.accent,
    required this.activeSegmentBackground,
    required this.activeSegmentBorder,
    required this.divider,
    required this.brightness,
  });

  static const ReaderColors dark = ReaderColors(
    canvasBackground: AppColors.darkBackground,
    surfaceBackground: AppColors.darkSurface,
    primaryText: AppColors.darkTextPrimary,
    secondaryText: AppColors.darkTextSecondary,
    accent: AppColors.darkPrimary,
    activeSegmentBackground: AppColors.darkPrimarySoft,
    activeSegmentBorder: AppColors.darkPrimary,
    divider: AppColors.darkBorder,
    brightness: Brightness.dark,
  );

  static const ReaderColors light = ReaderColors(
    canvasBackground: AppColors.lightBackground,
    surfaceBackground: AppColors.lightSurface,
    primaryText: AppColors.lightTextPrimary,
    secondaryText: AppColors.lightTextSecondary,
    accent: AppColors.lightPrimary,
    activeSegmentBackground: AppColors.lightPrimarySoft,
    activeSegmentBorder: AppColors.lightPrimary,
    divider: AppColors.lightBorder,
    brightness: Brightness.light,
  );

  static const ReaderColors sepia = ReaderColors(
    canvasBackground: AppColors.sepiaBackground,
    surfaceBackground: AppColors.sepiaSurface,
    primaryText: AppColors.sepiaTextPrimary,
    secondaryText: AppColors.sepiaTextSecondary,
    accent: AppColors.sepiaPrimary,
    activeSegmentBackground: AppColors.sepiaPrimarySoft,
    activeSegmentBorder: AppColors.sepiaPrimary,
    divider: AppColors.sepiaBorder,
    brightness: Brightness.light,
  );

  static ReaderColors forMode(ReaderThemeMode mode) {
    return switch (mode) {
      ReaderThemeMode.dark => dark,
      ReaderThemeMode.light => light,
      ReaderThemeMode.sepia => sepia,
    };
  }

  final Color canvasBackground;
  final Color surfaceBackground;
  final Color primaryText;
  final Color secondaryText;
  final Color accent;
  final Color activeSegmentBackground;
  final Color activeSegmentBorder;
  final Color divider;
  final Brightness brightness;

  @override
  ReaderColors copyWith({
    Color? canvasBackground,
    Color? surfaceBackground,
    Color? primaryText,
    Color? secondaryText,
    Color? accent,
    Color? activeSegmentBackground,
    Color? activeSegmentBorder,
    Color? divider,
    Brightness? brightness,
  }) {
    return ReaderColors(
      canvasBackground: canvasBackground ?? this.canvasBackground,
      surfaceBackground: surfaceBackground ?? this.surfaceBackground,
      primaryText: primaryText ?? this.primaryText,
      secondaryText: secondaryText ?? this.secondaryText,
      accent: accent ?? this.accent,
      activeSegmentBackground:
          activeSegmentBackground ?? this.activeSegmentBackground,
      activeSegmentBorder: activeSegmentBorder ?? this.activeSegmentBorder,
      divider: divider ?? this.divider,
      brightness: brightness ?? this.brightness,
    );
  }

  @override
  ReaderColors lerp(covariant ThemeExtension<ReaderColors>? other, double t) {
    if (other is! ReaderColors) return this;
    return ReaderColors(
      canvasBackground: Color.lerp(
        canvasBackground,
        other.canvasBackground,
        t,
      )!,
      surfaceBackground: Color.lerp(
        surfaceBackground,
        other.surfaceBackground,
        t,
      )!,
      primaryText: Color.lerp(primaryText, other.primaryText, t)!,
      secondaryText: Color.lerp(secondaryText, other.secondaryText, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      activeSegmentBackground: Color.lerp(
        activeSegmentBackground,
        other.activeSegmentBackground,
        t,
      )!,
      activeSegmentBorder: Color.lerp(
        activeSegmentBorder,
        other.activeSegmentBorder,
        t,
      )!,
      divider: Color.lerp(divider, other.divider, t)!,
      brightness: t < 0.5 ? brightness : other.brightness,
    );
  }
}

/// Application Material 3 [ThemeData] definitions for NARRA.
abstract final class AppTheme {
  static ThemeMode toMaterialThemeMode(AppThemeMode mode) {
    return switch (mode) {
      AppThemeMode.dark => ThemeMode.dark,
      AppThemeMode.light => ThemeMode.light,
      AppThemeMode.system => ThemeMode.system,
    };
  }

  static ThemeData get darkTheme {
    const ColorScheme colorScheme = ColorScheme(
      brightness: Brightness.dark,
      primary: AppColors.darkPrimary,
      onPrimary: AppColors.darkOnPrimary,
      primaryContainer: AppColors.darkSurfaceElevated,
      onPrimaryContainer: AppColors.darkTextPrimary,
      secondary: AppColors.darkPrimary,
      onSecondary: AppColors.darkOnPrimary,
      secondaryContainer: AppColors.darkSurfaceElevated,
      onSecondaryContainer: AppColors.darkTextPrimary,
      tertiary: Color(0xFF60A5FA),
      onTertiary: AppColors.darkOnPrimary,
      error: AppColors.error,
      onError: AppColors.darkBackground,
      surface: AppColors.darkSurface,
      onSurface: AppColors.darkTextPrimary,
      onSurfaceVariant: AppColors.darkTextSecondary,
      outline: AppColors.darkBorder,
      outlineVariant: Color(0xFF222530),
      shadow: Colors.black,
      scrim: Colors.black87,
      inverseSurface: AppColors.lightSurface,
      onInverseSurface: AppColors.lightTextPrimary,
      inversePrimary: AppColors.lightPrimary,
      surfaceContainerLowest: AppColors.darkBackground,
      surfaceContainerLow: Color(0xFF15171D),
      surfaceContainer: AppColors.darkSurface,
      surfaceContainerHigh: AppColors.darkSurfaceElevated,
      surfaceContainerHighest: Color(0xFF2B2F3D),
    );

    final TextTheme textTheme = AppTypography.buildTextTheme(
      primaryColor: AppColors.darkTextPrimary,
      secondaryColor: AppColors.darkTextSecondary,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: AppColors.darkBackground,
      textTheme: textTheme,
      extensions: const <ThemeExtension<dynamic>>[ReaderColors.dark],
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.darkBackground,
        foregroundColor: AppColors.darkTextPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge,
      ),
      cardTheme: CardThemeData(
        color: AppColors.darkSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: AppColors.darkBorder, width: 1),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.darkSurface,
        indicatorColor: AppColors.darkPrimarySoft,
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((states) {
          final bool selected = states.contains(WidgetState.selected);
          return textTheme.labelMedium!.copyWith(
            color: selected
                ? AppColors.darkPrimary
                : AppColors.darkTextSecondary,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData>((states) {
          final bool selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected
                ? AppColors.darkPrimary
                : AppColors.darkTextSecondary,
          );
        }),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.darkPrimary,
          foregroundColor: AppColors.darkOnPrimary,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.darkTextPrimary,
          side: const BorderSide(color: AppColors.darkBorder),
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.darkSurface,
        hintStyle: textTheme.bodyMedium?.copyWith(color: AppColors.darkTextMuted),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.darkBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.darkBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.darkPrimary, width: 1.5),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: AppColors.darkBorder,
        thickness: 1,
        space: 1,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: AppColors.darkPrimary,
        inactiveTrackColor: AppColors.darkBorder,
        thumbColor: AppColors.darkPrimary,
        overlayColor: AppColors.darkPrimarySoft,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.darkSurfaceElevated,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: AppColors.darkTextPrimary,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  static ThemeData get lightTheme {
    const ColorScheme colorScheme = ColorScheme(
      brightness: Brightness.light,
      primary: AppColors.lightPrimary,
      onPrimary: AppColors.lightOnPrimary,
      primaryContainer: AppColors.lightSurfaceElevated,
      onPrimaryContainer: AppColors.lightTextPrimary,
      secondary: AppColors.lightPrimary,
      onSecondary: AppColors.lightOnPrimary,
      secondaryContainer: AppColors.lightSurfaceElevated,
      onSecondaryContainer: AppColors.lightTextPrimary,
      tertiary: Color(0xFF2563EB),
      onTertiary: Colors.white,
      error: AppColors.errorLight,
      onError: Colors.white,
      surface: AppColors.lightSurface,
      onSurface: AppColors.lightTextPrimary,
      onSurfaceVariant: AppColors.lightTextSecondary,
      outline: AppColors.lightBorder,
      outlineVariant: Color(0xFFEEECE6),
      shadow: Color(0x1A000000),
      scrim: Colors.black54,
      inverseSurface: AppColors.darkSurface,
      onInverseSurface: AppColors.darkTextPrimary,
      inversePrimary: AppColors.darkPrimary,
      surfaceContainerLowest: AppColors.lightSurface,
      surfaceContainerLow: AppColors.lightBackground,
      surfaceContainer: AppColors.lightSurfaceElevated,
      surfaceContainerHigh: Color(0xFFEBE8E0),
      surfaceContainerHighest: Color(0xFFE2DED4),
    );

    final TextTheme textTheme = AppTypography.buildTextTheme(
      primaryColor: AppColors.lightTextPrimary,
      secondaryColor: AppColors.lightTextSecondary,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: AppColors.lightBackground,
      textTheme: textTheme,
      extensions: const <ThemeExtension<dynamic>>[ReaderColors.light],
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.lightBackground,
        foregroundColor: AppColors.lightTextPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge,
      ),
      cardTheme: CardThemeData(
        color: AppColors.lightSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: AppColors.lightBorder, width: 1),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.lightSurface,
        indicatorColor: AppColors.lightPrimarySoft,
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((states) {
          final bool selected = states.contains(WidgetState.selected);
          return textTheme.labelMedium!.copyWith(
            color: selected
                ? AppColors.lightPrimary
                : AppColors.lightTextSecondary,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData>((states) {
          final bool selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected
                ? AppColors.lightPrimary
                : AppColors.lightTextSecondary,
          );
        }),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.lightPrimary,
          foregroundColor: AppColors.lightOnPrimary,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.lightTextPrimary,
          side: const BorderSide(color: AppColors.lightBorder),
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.lightSurface,
        hintStyle: textTheme.bodyMedium?.copyWith(
          color: AppColors.lightTextMuted,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.lightBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.lightBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(
            color: AppColors.lightPrimary,
            width: 1.5,
          ),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: AppColors.lightBorder,
        thickness: 1,
        space: 1,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: AppColors.lightPrimary,
        inactiveTrackColor: AppColors.lightBorder,
        thumbColor: AppColors.lightPrimary,
        overlayColor: AppColors.lightPrimarySoft,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.lightTextPrimary,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: AppColors.lightSurface,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}
