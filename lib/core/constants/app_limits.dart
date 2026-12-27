/// Metadata for a curated Gemini Natural TTS prebuilt voice.
class GeminiVoiceOption {
  const GeminiVoiceOption({
    required this.name,
    required this.description,
  });

  final String name;
  final String description;
}

/// Application-wide numeric limits, safety clamps, and defaults for NARRA.
abstract final class AppLimits {
  // Gemini Natural TTS curated voices & quota-saving batch constants
  static const String defaultGeminiVoiceName = 'Aoede';
  static const int geminiTtsBatchMaxSegments = 3;
  static const int geminiTtsBatchMaxChars = 750;
  static const int geminiTtsCooldownSeconds = 60;
  static const double geminiTtsPrefetchTriggerRatio = 0.65;
  static const List<GeminiVoiceOption> geminiTtsVoices = <GeminiVoiceOption>[
    GeminiVoiceOption(
      name: 'Aoede',
      description: 'Warm, expressive storytelling voice',
    ),
    GeminiVoiceOption(
      name: 'Kore',
      description: 'Clear, balanced narrator voice',
    ),
    GeminiVoiceOption(
      name: 'Puck',
      description: 'Lively, upbeat conversational voice',
    ),
    GeminiVoiceOption(
      name: 'Charon',
      description: 'Deep, calm dramatic voice',
    ),
    GeminiVoiceOption(
      name: 'Fenrir',
      description: 'Bold, energetic action voice',
    ),
    GeminiVoiceOption(
      name: 'Zephyr',
      description: 'Soft, gentle relaxed voice',
    ),
  ];

  static String normalizeGeminiVoiceName(String? value) {
    final String trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) return defaultGeminiVoiceName;
    final String lower = trimmed.toLowerCase();
    for (final GeminiVoiceOption option in geminiTtsVoices) {
      if (option.name.toLowerCase() == lower) {
        return option.name;
      }
    }
    return trimmed;
  }
  // PDF import size limits (bytes)
  static const int bytesPerMegabyte = 1024 * 1024;
  static const int pdfSoftWarningMb = 50;
  static const int pdfHardLimitMb = 150;
  static const int pdfSoftWarningBytes = pdfSoftWarningMb * bytesPerMegabyte;
  static const int pdfHardLimitBytes = pdfHardLimitMb * bytesPerMegabyte;

  // Minimum non-whitespace character count to treat a PDF as having extractable text
  static const int minExtractableTextChars = 20;

  // Cover thumbnail target width in pixels
  static const int coverTargetWidthPx = 360;

  // Text segmentation character bounds
  static const int segmentTargetMinChars = 180;
  static const int segmentTargetMaxChars = 450;
  static const int segmentHardMaxChars = 1000;

  // Logical narration speed (1.0 = normal speaking speed)
  static const double minBaseRate = 0.5;
  static const double maxBaseRate = 2.0;
  static const double defaultBaseRate = 1.0;

  // Safe effective rate clamps after applying Adaptive Pacing multiplier
  static const double minEffectiveRate = 0.5;
  static const double maxEffectiveRate = 2.0;

  // Safe relative rate multiplier bounds for rule-based / AI pacing
  static const double minRateMultiplier = 0.75;
  static const double maxRateMultiplier = 1.25;

  // Maximum abrupt rate change between adjacent segments (PRD 6.3 / 6.6)
  static const double maxAdjacentRateDelta = 0.06;

  // TTS pitch bounds
  static const double minPitch = 0.5;
  static const double maxPitch = 2.0;
  static const double defaultPitch = 1.0;
  static const double minPitchAdjustment = -0.25;
  static const double maxPitchAdjustment = 0.25;

  // Pause bounds between narrated segments (milliseconds)
  static const int minPauseMs = 0;
  static const int maxPauseMs = 1500;
  static const int defaultPauseMs = 300;

  // Reader typography bounds
  static const double minFontSize = 14.0;
  static const double maxFontSize = 32.0;
  static const double defaultFontSize = 18.0;

  // Intensity and confidence bounds
  static const double minUnitScore = 0.0;
  static const double maxUnitScore = 1.0;

  static double clampBaseRate(double value) =>
      value.clamp(minBaseRate, maxBaseRate).toDouble();

  static double clampEffectiveRate(double value) =>
      value.clamp(minEffectiveRate, maxEffectiveRate).toDouble();

  static double clampRateMultiplier(double value) =>
      value.clamp(minRateMultiplier, maxRateMultiplier).toDouble();

  static double clampPitch(double value) =>
      value.clamp(minPitch, maxPitch).toDouble();

  static double clampPitchAdjustment(double value) =>
      value.clamp(minPitchAdjustment, maxPitchAdjustment).toDouble();

  static int clampPauseMs(int value) => value.clamp(minPauseMs, maxPauseMs);

  static double clampFontSize(double value) =>
      value.clamp(minFontSize, maxFontSize).toDouble();

  static double clampUnitScore(double value) =>
      value.clamp(minUnitScore, maxUnitScore).toDouble();

  /// Converts a NARRA logical speech rate (`1.0` = normal, range `0.5..2.0`)
  /// into the value expected by `flutter_tts` on Android, where `0.5` maps to
  /// Android `TextToSpeech.setSpeechRate(1.0f)` (plugin multiplies by `2.0f`).
  static double toFlutterTtsAndroidRate(double logicalRate) =>
      clampEffectiveRate(logicalRate) * 0.5;

  /// Smoothly steps [targetRate] from [previousRate] so adjacent segments do
  /// not jump by more than [maxDelta] (defaulting to [maxAdjacentRateDelta]).
  static double smoothRateTransition({
    required double previousRate,
    required double targetRate,
    double maxDelta = maxAdjacentRateDelta,
  }) {
    final double clampedTarget = clampEffectiveRate(targetRate);
    final double delta = clampedTarget - previousRate;
    if (delta.abs() <= maxDelta) {
      return clampedTarget;
    }
    final double stepped = delta > 0
        ? previousRate + maxDelta
        : previousRate - maxDelta;
    return clampEffectiveRate(stepped);
  }
}
