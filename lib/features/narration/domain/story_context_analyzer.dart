import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/constants/pacing_defaults.dart';
import 'package:narra/features/narration/domain/narration_metadata.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/reader/domain/text_segment.dart';

/// Pluggable contract for narrative pacing analysis (Phase 1-2 rule-based,
/// Phase 3 optional Gemini AI analyzer).
abstract interface class StoryContextAnalyzer {
  /// Version identifier persisted into `narration_metadata.analysis_version`.
  String get analysisVersion;

  /// Analyzes [count] segments starting at [startIndex] while inspecting
  /// surrounding context inside [segments] so paragraphs are never classified
  /// in isolation.
  Future<List<NarrationMetadata>> analyzeWindow({
    required List<TextSegment> segments,
    required int startIndex,
    required int count,
  });
}

/// Safe fallback builder used whenever pacing analysis fails or metadata is
/// unavailable so TTS playback never stalls (PRD Sections 4 & 6.5).
abstract final class NarrationMetadataFallback {
  static const String fallbackVersion = 'fallback-v1';

  static NarrationMetadata forSegment(
    TextSegment segment, {
    DateTime? now,
  }) {
    final MoodPacingProfile profile = PacingDefaults.profileFor(
      NarrationMood.unknown,
    );
    return NarrationMetadata(
      id: 'fallback_${segment.id}',
      segmentId: segment.id,
      mood: NarrationMood.unknown,
      intensity: AppLimits.clampUnitScore(profile.defaultIntensity),
      rateMultiplier: AppLimits.clampRateMultiplier(profile.rateMultiplier),
      pitchAdjustment: AppLimits.clampPitchAdjustment(profile.pitchAdjustment),
      pauseAfterMs: AppLimits.clampPauseMs(profile.pauseAfterMs),
      source: NarrationSource.fallback,
      confidence: 0.0,
      analysisVersion: fallbackVersion,
      updatedAt: (now ?? DateTime.now()).toUtc(),
    );
  }
}
