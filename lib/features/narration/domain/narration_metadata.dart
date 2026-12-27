import 'package:narra/features/narration/domain/narration_mood.dart';

const Object _sentinel = Object();

/// Immutable Adaptive Pacing metadata for a single [TextSegment]
/// (PRD Section 6.2 & 8.4).
class NarrationMetadata {
  const NarrationMetadata({
    required this.id,
    required this.segmentId,
    required this.mood,
    required this.intensity,
    required this.rateMultiplier,
    this.pitchAdjustment,
    required this.pauseAfterMs,
    required this.source,
    this.confidence,
    required this.analysisVersion,
    required this.updatedAt,
  });

  final String id;
  final String segmentId;
  final NarrationMood mood;

  /// Normalized narrative intensity in `[0.0, 1.0]`.
  final double intensity;

  /// Relative rate multiplier applied against user base rate.
  final double rateMultiplier;

  /// Optional relative pitch offset (e.g. `-0.04` to `+0.04`).
  final double? pitchAdjustment;

  /// Pause applied after finishing this segment, in milliseconds.
  final int pauseAfterMs;

  final NarrationSource source;

  /// Optional classifier confidence in `[0.0, 1.0]`.
  final double? confidence;

  final String analysisVersion;
  final DateTime updatedAt;

  NarrationMetadata copyWith({
    String? id,
    String? segmentId,
    NarrationMood? mood,
    double? intensity,
    double? rateMultiplier,
    Object? pitchAdjustment = _sentinel,
    int? pauseAfterMs,
    NarrationSource? source,
    Object? confidence = _sentinel,
    String? analysisVersion,
    DateTime? updatedAt,
  }) {
    return NarrationMetadata(
      id: id ?? this.id,
      segmentId: segmentId ?? this.segmentId,
      mood: mood ?? this.mood,
      intensity: intensity ?? this.intensity,
      rateMultiplier: rateMultiplier ?? this.rateMultiplier,
      pitchAdjustment: identical(pitchAdjustment, _sentinel)
          ? this.pitchAdjustment
          : pitchAdjustment as double?,
      pauseAfterMs: pauseAfterMs ?? this.pauseAfterMs,
      source: source ?? this.source,
      confidence: identical(confidence, _sentinel)
          ? this.confidence
          : confidence as double?,
      analysisVersion: analysisVersion ?? this.analysisVersion,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is NarrationMetadata &&
        other.id == id &&
        other.segmentId == segmentId &&
        other.mood == mood &&
        other.intensity == intensity &&
        other.rateMultiplier == rateMultiplier &&
        other.pitchAdjustment == pitchAdjustment &&
        other.pauseAfterMs == pauseAfterMs &&
        other.source == source &&
        other.confidence == confidence &&
        other.analysisVersion == analysisVersion &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    segmentId,
    mood,
    intensity,
    rateMultiplier,
    pitchAdjustment,
    pauseAfterMs,
    source,
    confidence,
    analysisVersion,
    updatedAt,
  );

  @override
  String toString() =>
      'NarrationMetadata(segmentId: $segmentId, mood: ${mood.storageValue}, rate: $rateMultiplier, pause: ${pauseAfterMs}ms, source: ${source.storageValue})';
}
