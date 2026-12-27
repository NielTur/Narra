import 'package:flutter/foundation.dart';
import 'package:narra/core/utils/language_detector.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/narration/domain/playback_state.dart';

/// Lightweight metadata describing an installed device TTS voice.
@immutable
class TtsVoiceInfo {
  const TtsVoiceInfo({
    required this.name,
    required this.locale,
  });

  final String name;
  final String locale;

  /// Map payload expected by `flutter_tts`'s `setVoice`.
  Map<String, String> toVoiceMap() => <String, String>{
    'name': name,
    'locale': locale,
  };

  /// Clean human-friendly label combining locale and voice identifier.
  String get displayLabel {
    final String cleanLocale = locale.trim();
    if (cleanLocale.isEmpty) return name;
    return '$cleanLocale · $name';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TtsVoiceInfo &&
        other.name == name &&
        other.locale == locale;
  }

  @override
  int get hashCode => Object.hash(name, locale);

  @override
  String toString() => 'TtsVoiceInfo(name: $name, locale: $locale)';
}

/// Callback invoked as the TTS engine reports spoken word boundaries relative
/// to the string passed into [TtsAdapter.speak].
typedef TtsProgressCallback = void Function(int start, int end, String word);

/// Callback invoked when the TTS engine reports an error message.
typedef TtsErrorCallback = void Function(String message);

/// Callback invoked when the active voice synthesis engine changes (e.g.
/// Gemini Natural TTS vs Gemini Offline cache vs Android offline TTS).
typedef VoiceEngineCallback =
    void Function(VoiceEngineSource engine, String? fallbackNotice);

/// Callback invoked as multi-segment Gemini audio playback advances across
/// segments and word boundaries inside a single synthesized batch.
typedef BatchProgressCallback =
    void Function(int segmentIndex, int? wordStart, int? wordEnd);

/// One playable segment entry within a quota-saving multi-segment TTS batch.
@immutable
class NarrationBatchSegment {
  const NarrationBatchSegment({
    required this.segmentIndex,
    required this.displayContent,
    required this.spokenText,
    this.bodyOffsetInContent = 0,
    this.leadInLength = 0,
  });

  final int segmentIndex;
  final String displayContent;
  final String spokenText;
  final int bodyOffsetInContent;
  final int leadInLength;
}

/// Offline quality ranker for installed Android TTS voices so auto-selection
/// and the Settings voice picker prefer modern neural/HD voices matching the
/// book's language over legacy robotic voices.
abstract final class TtsVoiceRanker {
  static final RegExp _googleNeuralNetwork = RegExp(
    r'^[a-z]{2}-[a-z]{2}-x-[a-z0-9]+-network$',
    caseSensitive: false,
  );
  static final RegExp _googleNeuralLocal = RegExp(
    r'^[a-z]{2}-[a-z]{2}-x-[a-z0-9]+-local$',
    caseSensitive: false,
  );

  /// Whether [voice] is a modern high-quality neural / HD voice suitable for
  /// marking as `'Rekomendasi'` in Settings.
  static bool isRecommendedVoice(TtsVoiceInfo voice) {
    final String name = voice.name.trim().toLowerCase();
    if (name.isEmpty) return false;
    if (name.contains('espeak') ||
        name.contains('pico') ||
        name.contains('compact')) {
      return false;
    }
    return _googleNeuralNetwork.hasMatch(name) ||
        _googleNeuralLocal.hasMatch(name) ||
        name.contains('neural') ||
        name.contains('wavenet') ||
        name.contains('studio') ||
        name.contains('natural') ||
        name.contains('enhanced');
  }

  /// Scores [voice] for naturalness and optional [preferredLanguage] match.
  static int scoreVoice(
    TtsVoiceInfo voice, {
    BookLanguage? preferredLanguage,
  }) {
    int score = 0;
    final String name = voice.name.trim().toLowerCase();
    final String locale = voice.locale.trim().toLowerCase().replaceAll(
      '_',
      '-',
    );

    if (preferredLanguage != null) {
      final String targetLocale = preferredLanguage.bcp47Locale.toLowerCase();
      final String targetLang = targetLocale.split('-').first;
      if (locale == targetLocale || name.startsWith('$targetLocale-')) {
        score += 1000;
      } else if (locale.startsWith('$targetLang-') ||
          locale == targetLang ||
          name.startsWith('$targetLang-')) {
        score += 800;
      }
    }

    if (_googleNeuralNetwork.hasMatch(name)) {
      score += 220;
    } else if (_googleNeuralLocal.hasMatch(name)) {
      score += 200;
    } else if (name.contains('neural') ||
        name.contains('wavenet') ||
        name.contains('studio') ||
        name.contains('natural')) {
      score += 160;
    } else if (name.contains('enhanced') || name.contains('hd')) {
      score += 110;
    } else if (name.contains('network')) {
      score += 90;
    } else if (name.contains('local')) {
      score += 70;
    }

    if (name.contains('espeak') ||
        name.contains('pico') ||
        name.contains('compact') ||
        name.contains('legacy')) {
      score -= 120;
    }

    return score;
  }

  /// Picks the highest-ranked installed voice matching [language], or `null`
  /// when no installed voice matches that language.
  static TtsVoiceInfo? selectBestVoice(
    List<TtsVoiceInfo> voices,
    BookLanguage language,
  ) {
    final String langPrefix = language.bcp47Locale
        .toLowerCase()
        .split('-')
        .first;
    final List<TtsVoiceInfo> matching = voices
        .where((TtsVoiceInfo v) {
          final String loc = v.locale.trim().toLowerCase().replaceAll('_', '-');
          final String name = v.name.trim().toLowerCase();
          return loc == langPrefix ||
              loc.startsWith('$langPrefix-') ||
              name.startsWith('$langPrefix-');
        })
        .toList(growable: false);
    if (matching.isEmpty) return null;

    final List<TtsVoiceInfo> ranked = List<TtsVoiceInfo>.of(matching)
      ..sort((TtsVoiceInfo a, TtsVoiceInfo b) {
        final int cmp = scoreVoice(
          b,
          preferredLanguage: language,
        ).compareTo(scoreVoice(a, preferredLanguage: language));
        return cmp != 0 ? cmp : a.name.compareTo(b.name);
      });
    return ranked.first;
  }

  /// Returns a new sorted list putting recommended natural voices first.
  static List<TtsVoiceInfo> sortVoicesForPicker(
    List<TtsVoiceInfo> voices, {
    BookLanguage? preferredLanguage,
  }) {
    final List<TtsVoiceInfo> copy = List<TtsVoiceInfo>.of(voices);
    copy.sort((TtsVoiceInfo a, TtsVoiceInfo b) {
      final int recCmp = (isRecommendedVoice(b) ? 1 : 0).compareTo(
        isRecommendedVoice(a) ? 1 : 0,
      );
      if (recCmp != 0) return recCmp;
      final int scoreCmp = scoreVoice(
        b,
        preferredLanguage: preferredLanguage,
      ).compareTo(scoreVoice(a, preferredLanguage: preferredLanguage));
      if (scoreCmp != 0) return scoreCmp;
      final int locCmp = a.locale.compareTo(b.locale);
      return locCmp != 0 ? locCmp : a.name.compareTo(b.name);
    });
    return copy;
  }
}

/// Abstract platform TTS adapter so [NarrationController] stays deterministic
/// and testable with a fake adapter.
abstract interface class TtsAdapter {
  Future<void> initialize();

  Future<List<TtsVoiceInfo>> getAvailableVoices();

  /// Configures speaking speed using NARRA's logical rate (`0.5..2.0`,
  /// `1.0` = normal). Implementations handle platform scaling internally.
  Future<void> setSpeechRate(double logicalRate);

  /// Configures pitch in `[0.5, 2.0]` when supported by the TTS engine.
  Future<void> setPitch(double pitch);

  /// Selects an installed voice by [voiceName], or resets to the device
  /// default when `null` or empty.
  Future<void> setVoice(String? voiceName);

  /// Starts speaking [text]. Completion is signaled asynchronously via the
  /// callback registered with [setOnComplete].
  Future<void> speak(String text);

  /// Immediately stops any ongoing utterance and releases active audio focus.
  Future<void> stop();

  Future<void> dispose();

  void setOnStart(VoidCallback? callback);

  void setOnComplete(VoidCallback? callback);

  void setOnCancel(VoidCallback? callback);

  void setOnError(TtsErrorCallback? callback);

  void setOnProgress(TtsProgressCallback? callback);

  /// Triggered when the OS interrupts audio focus or audio becomes noisy
  /// (e.g., headphones unplugged).
  void setOnAudioInterruption(VoidCallback? callback);
}

/// Optional extended [TtsAdapter] contract for adapters supporting expressive
/// mood/context-aware synthesis (e.g. Gemini Natural TTS), true mid-clip
/// pause/resume, and engine status reporting while keeping base [TtsAdapter]
/// 100% backwards-compatible for existing test fakes and platform adapters.
abstract interface class ExpressiveTtsAdapter implements TtsAdapter {
  @override
  Future<void> speak(
    String text, {
    String? bookId,
    NarrationMood? mood,
    double? intensity,
    String? nextSegmentText,
    NarrationMood? nextMood,
    BookLanguage? bookLanguage,
    bool forceOffline = false,
  });

  /// Speaks a quota-saving batch of 1..4 segments as a single cached/synthesized
  /// Gemini audio clip. Returns `true` when handled by Gemini (either from local
  /// offline vault or newly synthesized); returns `false` when Gemini is
  /// disabled, uncached offline, or in 429 cooldown so the controller can speak
  /// the current segment via offline Android TTS with natural prosody.
  Future<bool> speakBatch({
    required String bookId,
    required List<NarrationBatchSegment> batch,
    required NarrationMood mood,
    required double intensity,
    String? nextBatchText,
    NarrationMood? nextBatchMood,
    BookLanguage? bookLanguage,
  });

  /// Configures the detected book language for auto-voice selection on offline
  /// Android TTS when `selectedVoice == null`.
  Future<void> setBookLanguage(BookLanguage language);

  /// Enables or disables sentence-level micro-prosody & breath pauses for
  /// offline Android TTS.
  Future<void> setNaturalOfflineProsody(bool enabled);

  /// Attempts true in-place audio pause (without discarding the loaded clip).
  /// Returns `true` when paused in-place, or `false` if the active engine does
  /// not support true pause (e.g. Android TTS) and the caller should stop and
  /// use substring resume.
  Future<bool> pause();

  /// Resumes a clip previously paused via [pause]. Returns `true` if resumed.
  Future<bool> resume();

  /// Whether a genuinely paused audio clip is currently ready to resume.
  bool get hasPausedClip;

  /// Emits `true` while network audio synthesis is in flight and `false` once
  /// playback begins, fails, or is canceled.
  void setOnSynthesisStateChanged(ValueChanged<bool>? callback);

  /// Emits the active voice engine and an optional non-sensitive fallback
  /// notice whenever synthesis selects or falls back between engines.
  void setOnVoiceEngineChanged(VoiceEngineCallback? callback);

  /// Emits segment + word-level progress while playing a multi-segment Gemini
  /// batch clip.
  void setOnBatchProgress(BatchProgressCallback? callback);
}
