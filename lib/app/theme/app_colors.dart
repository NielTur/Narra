import 'package:flutter/material.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';

/// NARRA visual color palette (Dark Obsidian, Light Warm Paper, Reader Sepia).
abstract final class AppColors {
  // Dark Mode — Obsidian & Electric Violet
  static const Color darkBackground = Color(0xFF111216);
  static const Color darkSurface = Color(0xFF1A1C23);
  static const Color darkSurfaceElevated = Color(0xFF232631);
  static const Color darkBorder = Color(0xFF2C303D);
  static const Color darkPrimary = Color(0xFF8B7CF6);
  static const Color darkPrimarySoft = Color(0x268B7CF6);
  static const Color darkOnPrimary = Color(0xFF0E0D16);
  static const Color darkTextPrimary = Color(0xFFECEEF4);
  static const Color darkTextSecondary = Color(0xFFA0A5B8);
  static const Color darkTextMuted = Color(0xFF6E7387);

  // Light Mode — Warm Paper & Deep Violet
  static const Color lightBackground = Color(0xFFFAF9F6);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceElevated = Color(0xFFF2F0EA);
  static const Color lightBorder = Color(0xFFE5E2DA);
  static const Color lightPrimary = Color(0xFF6D5CE7);
  static const Color lightPrimarySoft = Color(0x1F6D5CE7);
  static const Color lightOnPrimary = Color(0xFFFFFFFF);
  static const Color lightTextPrimary = Color(0xFF1A1C22);
  static const Color lightTextSecondary = Color(0xFF5D6170);
  static const Color lightTextMuted = Color(0xFF8B8F9E);

  // Reader Sepia Canvas
  static const Color sepiaBackground = Color(0xFFF4ECD8);
  static const Color sepiaSurface = Color(0xFFEBE0C7);
  static const Color sepiaBorder = Color(0xFFD9CBAE);
  static const Color sepiaPrimary = Color(0xFF7A5636);
  static const Color sepiaPrimarySoft = Color(0x247A5636);
  static const Color sepiaTextPrimary = Color(0xFF3B2F23);
  static const Color sepiaTextSecondary = Color(0xFF6E5C49);

  // Semantic feedback tones
  static const Color success = Color(0xFF4ADE80);
  static const Color warning = Color(0xFFFBBF24);
  static const Color error = Color(0xFFF87171);
  static const Color errorLight = Color(0xFFDC2626);

  // Adaptive Pacing mood accents
  static Color moodColor(NarrationMood mood) {
    return switch (mood) {
      NarrationMood.calm => const Color(0xFF60A5FA),
      NarrationMood.dialogue => const Color(0xFF34D399),
      NarrationMood.romantic => const Color(0xFFF472B6),
      NarrationMood.tense => const Color(0xFFF59E0B),
      NarrationMood.action => const Color(0xFFFB7185),
      NarrationMood.emotional => const Color(0xFFA78BFA),
      NarrationMood.unknown => const Color(0xFF94A3B8),
    };
  }
}
