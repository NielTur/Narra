import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/domain/narration_metadata.dart';
import 'package:narra/features/reader/domain/text_segment.dart';

const Object _sentinel = Object();

/// Lifecycle status of the NARRA narration playback engine (PRD Section 10.4).
enum PlaybackStatus {
  idle,
  loading,
  playing,
  paused,
  stopped,
  completed,
  error,
}

/// Active speech synthesis engine for the current/latest utterance.
enum VoiceEngineSource {
  android,
  gemini,
  geminiOffline,
  androidFallback,
}

/// Immutable state snapshot exposed by [NarrationController].
class PlaybackState {
  const PlaybackState({
    this.status = PlaybackStatus.idle,
    this.book,
    this.segments = const <TextSegment>[],
    this.currentIndex = 0,
    this.currentMetadata,
    this.activeWordStart,
    this.activeWordEnd,
    this.effectiveRate = AppLimits.defaultBaseRate,
    this.baseRate = AppLimits.defaultBaseRate,
    this.adaptivePacingEnabled = true,
    this.userRateOverride,
    this.errorMessage,
    this.activeVoiceEngine = VoiceEngineSource.android,
    this.isSynthesizingAudio = false,
    this.voiceFallbackNotice,
    this.aiFallbackNotice,
  });

  factory PlaybackState.initial({
    double baseRate = AppLimits.defaultBaseRate,
    bool adaptivePacingEnabled = true,
  }) {
    final double clampedBase = AppLimits.clampBaseRate(baseRate);
    return PlaybackState(
      status: PlaybackStatus.idle,
      baseRate: clampedBase,
      effectiveRate: clampedBase,
      adaptivePacingEnabled: adaptivePacingEnabled,
    );
  }

  final PlaybackStatus status;
  final Book? book;
  final List<TextSegment> segments;
  final int currentIndex;
  final NarrationMetadata? currentMetadata;
  final int? activeWordStart;
  final int? activeWordEnd;
  final double effectiveRate;
  final double baseRate;
  final bool adaptivePacingEnabled;
  final double? userRateOverride;
  final String? errorMessage;
  final VoiceEngineSource activeVoiceEngine;
  final bool isSynthesizingAudio;
  final String? voiceFallbackNotice;
  final String? aiFallbackNotice;

  bool get hasActiveBook => book != null && segments.isNotEmpty;

  TextSegment? get currentSegment {
    if (segments.isEmpty || currentIndex < 0 || currentIndex >= segments.length) {
      return null;
    }
    return segments[currentIndex];
  }

  bool get isPlaying => status == PlaybackStatus.playing;

  bool get isPaused => status == PlaybackStatus.paused;

  /// Normalized reading/narration progress fraction in `[0.0, 1.0]`.
  double get progressPercent {
    if (segments.isEmpty) return 0.0;
    if (status == PlaybackStatus.completed) return 1.0;
    final int clampedIndex = currentIndex.clamp(0, segments.length);
    return (clampedIndex / segments.length).clamp(0.0, 1.0).toDouble();
  }

  PlaybackState copyWith({
    PlaybackStatus? status,
    Object? book = _sentinel,
    List<TextSegment>? segments,
    int? currentIndex,
    Object? currentMetadata = _sentinel,
    Object? activeWordStart = _sentinel,
    Object? activeWordEnd = _sentinel,
    double? effectiveRate,
    double? baseRate,
    bool? adaptivePacingEnabled,
    Object? userRateOverride = _sentinel,
    Object? errorMessage = _sentinel,
    VoiceEngineSource? activeVoiceEngine,
    bool? isSynthesizingAudio,
    Object? voiceFallbackNotice = _sentinel,
    Object? aiFallbackNotice = _sentinel,
  }) {
    return PlaybackState(
      status: status ?? this.status,
      book: identical(book, _sentinel) ? this.book : book as Book?,
      segments: segments ?? this.segments,
      currentIndex: currentIndex ?? this.currentIndex,
      currentMetadata: identical(currentMetadata, _sentinel)
          ? this.currentMetadata
          : currentMetadata as NarrationMetadata?,
      activeWordStart: identical(activeWordStart, _sentinel)
          ? this.activeWordStart
          : activeWordStart as int?,
      activeWordEnd: identical(activeWordEnd, _sentinel)
          ? this.activeWordEnd
          : activeWordEnd as int?,
      effectiveRate: effectiveRate ?? this.effectiveRate,
      baseRate: baseRate ?? this.baseRate,
      adaptivePacingEnabled:
          adaptivePacingEnabled ?? this.adaptivePacingEnabled,
      userRateOverride: identical(userRateOverride, _sentinel)
          ? this.userRateOverride
          : userRateOverride as double?,
      errorMessage: identical(errorMessage, _sentinel)
          ? this.errorMessage
          : errorMessage as String?,
      activeVoiceEngine: activeVoiceEngine ?? this.activeVoiceEngine,
      isSynthesizingAudio: isSynthesizingAudio ?? this.isSynthesizingAudio,
      voiceFallbackNotice: identical(voiceFallbackNotice, _sentinel)
          ? this.voiceFallbackNotice
          : voiceFallbackNotice as String?,
      aiFallbackNotice: identical(aiFallbackNotice, _sentinel)
          ? this.aiFallbackNotice
          : aiFallbackNotice as String?,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PlaybackState &&
        other.status == status &&
        other.book == book &&
        identical(other.segments, segments) &&
        other.currentIndex == currentIndex &&
        other.currentMetadata == currentMetadata &&
        other.activeWordStart == activeWordStart &&
        other.activeWordEnd == activeWordEnd &&
        other.effectiveRate == effectiveRate &&
        other.baseRate == baseRate &&
        other.adaptivePacingEnabled == adaptivePacingEnabled &&
        other.userRateOverride == userRateOverride &&
        other.errorMessage == errorMessage &&
        other.activeVoiceEngine == activeVoiceEngine &&
        other.isSynthesizingAudio == isSynthesizingAudio &&
        other.voiceFallbackNotice == voiceFallbackNotice &&
        other.aiFallbackNotice == aiFallbackNotice;
  }

  @override
  int get hashCode => Object.hash(
    status,
    book,
    segments,
    currentIndex,
    currentMetadata,
    activeWordStart,
    activeWordEnd,
    effectiveRate,
    baseRate,
    adaptivePacingEnabled,
    userRateOverride,
    errorMessage,
    activeVoiceEngine,
    isSynthesizingAudio,
    voiceFallbackNotice,
    aiFallbackNotice,
  );

  @override
  String toString() =>
      'PlaybackState(status: ${status.name}, book: ${book?.id}, index: $currentIndex/${segments.length}, effectiveRate: $effectiveRate, adaptive: $adaptivePacingEnabled, engine: ${activeVoiceEngine.name}, synth: $isSynthesizingAudio)';
}
