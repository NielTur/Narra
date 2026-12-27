import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/constants/pacing_defaults.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/core/errors/error_mapper.dart';
import 'package:narra/core/services/secure_storage_service.dart';
import 'package:narra/core/utils/language_detector.dart';
import 'package:narra/database/daos/narration_metadata_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/data/fallback_story_analyzer.dart';
import 'package:narra/features/narration/data/gemini_story_analyzer.dart';
import 'package:narra/features/narration/data/rule_based_story_analyzer.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/data/tts_providers.dart';
import 'package:narra/features/narration/domain/narration_metadata.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/narration/domain/playback_state.dart';
import 'package:narra/features/narration/domain/story_context_analyzer.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/features/settings/data/settings_repository.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:narra/features/settings/presentation/settings_controller.dart';

export 'package:narra/features/narration/data/tts_adapter.dart'
    show TtsAdapter, TtsVoiceInfo;
export 'package:narra/features/narration/data/tts_providers.dart'
    show ttsAdapterProvider;

/// Incremented whenever reading progress is persisted so Library and Home views
/// automatically refresh without tight controller coupling.
final StateProvider<int> progressRevisionProvider = StateProvider<int>(
  (ref) => 0,
);

/// Active [StoryContextAnalyzer] implementation: uses optional Gemini AI
/// analysis when enabled, consented, and configured with a user API key, and
/// falls back seamlessly to local offline [RuleBasedStoryAnalyzer] otherwise.
final Provider<StoryContextAnalyzer> storyContextAnalyzerProvider =
    Provider<StoryContextAnalyzer>((ref) {
      final NarrationMetadataDao metadataDao = ref.watch(
        narrationMetadataDaoProvider,
      );
      final SecureStorageService secureStorage = ref.watch(
        secureStorageServiceProvider,
      );
      final RuleBasedStoryAnalyzer ruleBased = RuleBasedStoryAnalyzer(
        metadataDao: metadataDao,
      );
      final GeminiStoryAnalyzer gemini = GeminiStoryAnalyzer(
        secureStorage: secureStorage,
      );
      ref.onDispose(gemini.dispose);
      return FallbackStoryAnalyzer(
        ruleBasedAnalyzer: ruleBased,
        geminiAnalyzer: gemini,
        metadataDao: metadataDao,
        autoPrefetchNextWindow: true,
        loadSettings: () async {
          final UserSettings? current = ref
              .read(settingsControllerProvider)
              .valueOrNull;
          if (current != null) return current;
          try {
            return await ref.read(settingsRepositoryProvider).loadSettings();
          } catch (_) {
            return UserSettings.defaults();
          }
        },
      );
    });

/// Global narration playback state machine provider.
final NotifierProvider<NarrationController, PlaybackState>
narrationControllerProvider =
    NotifierProvider<NarrationController, PlaybackState>(
      NarrationController.new,
    );

class NarrationController extends Notifier<PlaybackState> {
  static const int _analysisWindowSize = 6;
  static const Duration _ruleBasedCacheTtl = Duration(seconds: 60);

  /// Spoken lead-in prefixed when reading footnote segments aloud so listeners
  /// distinguish glosses/notes from novel dialogue.
  static const String footnoteSpokenLeadIn = 'Catatan kaki: ';

  /// Matches leading footnote markers (`¹`, `*`, `†`, `[1]`, `1.`, `1 `) so
  /// they are omitted from spoken speech while preserving highlight offsets.
  static final RegExp _footnoteLeadingMarkerRegex = RegExp(
    r'^\s*(?:[\u00B9\u00B2\u00B3\u2070\u2074-\u2079]+|[*†‡§]+|\[\s*\d+\s*\]|\(\s*\d+\s*\)|\d{1,3}[.)]?)(?:\s+|(?=[\p{L}"“‘(\[]))',
    unicode: true,
  );

  static const int _footnoteGentlePauseMs = 500;

  late TtsAdapter _tts;
  final Map<String, NarrationMetadata> _metadataCache =
      <String, NarrationMetadata>{};
  final Map<String, DateTime> _ruleBasedCacheTimestamps = <String, DateTime>{};

  int _sessionToken = 0;
  int? _activeUtteranceToken;
  bool _disposed = false;

  Timer? _pauseTimer;
  Completer<void>? _pauseCompleter;

  // Substring offset tracking for Android TTS pause/resume alignment.
  int _spokenSubstringOffset = 0;
  int _spokenLeadInLength = 0;
  int _lastKnownWordStart = 0;
  int _pausedCharOffset = 0;

  // Mirrored TTS preferences kept in sync with SettingsController.
  double _basePitch = AppLimits.defaultPitch;
  String? _selectedVoice;
  bool _readFootnotesAloud = true;
  bool _naturalOfflineProsody = true;
  bool _aiAnalysisEnabled = false;
  bool _aiConsentAccepted = false;
  BookLanguage _bookLanguage = BookLanguage.indonesian;
  int? _activeBatchEndIndex;

  bool get _isAiEligible => _aiAnalysisEnabled && _aiConsentAccepted;

  _NarrationLifecycleObserver? _lifecycleObserver;

  @override
  PlaybackState build() {
    _disposed = false;
    _tts = ref.read(ttsAdapterProvider);
    _wireTtsCallbacks();
    _attachLifecycleObserver();

    final StoryContextAnalyzer analyzer = ref.read(
      storyContextAnalyzerProvider,
    );
    if (analyzer is FallbackStoryAnalyzer) {
      analyzer.setOnAiStatusChanged((String? notice) {
        if (_disposed) return;
        if (state.aiFallbackNotice != notice) {
          state = state.copyWith(aiFallbackNotice: notice);
        }
      });
    }

    final UserSettings? loadedSettings = ref
        .read(settingsControllerProvider)
        .valueOrNull;
    if (loadedSettings != null) {
      _basePitch = AppLimits.clampPitch(loadedSettings.pitch);
      _selectedVoice = loadedSettings.selectedVoice;
      _readFootnotesAloud = loadedSettings.readFootnotesAloud;
      _naturalOfflineProsody = loadedSettings.naturalOfflineProsody;
      _aiAnalysisEnabled = loadedSettings.aiAnalysisEnabled;
      _aiConsentAccepted = loadedSettings.aiConsentAccepted;
    }

    ref.listen<AsyncValue<UserSettings>>(settingsControllerProvider, (
      AsyncValue<UserSettings>? previous,
      AsyncValue<UserSettings> next,
    ) {
      final UserSettings? settings = next.valueOrNull;
      if (settings != null && !_disposed) {
        _syncFromUserSettings(settings);
      }
    });

    ref.listen<int>(analysisCacheRevisionProvider, (int? prev, int next) {
      if (!_disposed && prev != null && prev != next) {
        _metadataCache.clear();
        _ruleBasedCacheTimestamps.clear();
        if (state.hasActiveBook) {
          unawaited(_refreshCurrentMetadata());
        }
      }
    });

    ref.onDispose(() {
      _disposed = true;
      _bumpSessionToken();
      _detachLifecycleObserver();
      _clearTtsCallbacks();
      if (analyzer is FallbackStoryAnalyzer) {
        analyzer.setOnAiStatusChanged(null);
      }
      unawaited(_tts.stop());
    });

    return PlaybackState.initial(
      baseRate: loadedSettings?.baseRate ?? AppLimits.defaultBaseRate,
      adaptivePacingEnabled: loadedSettings?.adaptivePacingEnabled ?? true,
    );
  }

  /// Loads [book] and its ordered [segments] into the narration engine.
  /// If the same book is already actively playing or paused, preserves current
  /// playback rather than resetting the user's listening session.
  Future<void> loadBook(
    Book book,
    List<TextSegment> segments, {
    int initialIndex = 0,
    bool autoPlay = false,
  }) async {
    if (_disposed) return;

    // Preserve active playback when re-entering Reader for the same book.
    final bool isSameActiveBook =
        state.book?.id == book.id &&
        state.segments.length == segments.length &&
        (state.isPlaying || state.isPaused);
    if (isSameActiveBook) {
      if (autoPlay && state.isPaused) {
        await resume();
      }
      return;
    }

    final int token = _bumpSessionToken();
    _resetWordTracking();
    _metadataCache.clear();
    _ruleBasedCacheTimestamps.clear();

    await _tts.stop();
    if (_isStale(token)) return;

    await _ensureSettingsSynced();
    if (_isStale(token)) return;

    final List<TextSegment> immutableSegments = List<TextSegment>.unmodifiable(
      segments,
    );
    _bookLanguage = LanguageDetector.detectFromSegments(
      immutableSegments.map((TextSegment s) => s.content).toList(growable: false),
    );
    final TtsAdapter tts = _tts;
    if (tts is ExpressiveTtsAdapter) {
      unawaited(tts.setBookLanguage(_bookLanguage).catchError((_) {}));
      unawaited(
        tts.setNaturalOfflineProsody(_naturalOfflineProsody).catchError((_) {}),
      );
    }

    final int safeIndex = immutableSegments.isEmpty
        ? 0
        : initialIndex.clamp(0, immutableSegments.length - 1);

    state = state.copyWith(
      status: autoPlay && immutableSegments.isNotEmpty
          ? PlaybackStatus.loading
          : PlaybackStatus.idle,
      book: book,
      segments: immutableSegments,
      currentIndex: safeIndex,
      currentMetadata: null,
      activeWordStart: null,
      activeWordEnd: null,
      userRateOverride: null,
      errorMessage: null,
      effectiveRate: _computeEffectiveRate(
        baseRate: state.baseRate,
        adaptivePacingEnabled: state.adaptivePacingEnabled,
        userRateOverride: null,
        metadata: null,
      ),
    );

    if (immutableSegments.isEmpty) {
      return;
    }

    final NarrationMetadata metadata = await _resolveMetadataForIndex(
      safeIndex,
    );
    if (_isStale(token)) return;

    state = state.copyWith(
      currentMetadata: metadata,
      effectiveRate: _computeEffectiveRate(
        baseRate: state.baseRate,
        adaptivePacingEnabled: state.adaptivePacingEnabled,
        userRateOverride: state.userRateOverride,
        metadata: metadata,
      ),
    );

    if (autoPlay) {
      await _speakSegmentAt(safeIndex, token: token, startOffset: 0);
    }
  }

  /// Starts narration from the current segment (or resumes if paused).
  Future<void> play() async {
    if (_disposed || !state.hasActiveBook) return;
    if (state.isPlaying) return;

    if (state.isPaused) {
      await resume();
      return;
    }

    final int token = _bumpSessionToken();
    _resetWordTracking();

    await _ensureSettingsSynced();
    if (_isStale(token)) return;

    int targetIndex = state.currentIndex.clamp(0, state.segments.length - 1);
    if (state.status == PlaybackStatus.completed &&
        targetIndex >= state.segments.length - 1) {
      targetIndex = 0;
    }

    await _speakSegmentAt(targetIndex, token: token, startOffset: 0);
  }

  /// Pauses active narration, storing the current character offset for accurate
  /// substring resume and persisting reading progress.
  Future<void> pause() async {
    if (_disposed || !state.hasActiveBook) return;
    if (!state.isPlaying && state.status != PlaybackStatus.loading) return;

    final int? preservedBatchEnd = _activeBatchEndIndex;
    _bumpSessionToken();

    final TextSegment? segment = state.currentSegment;
    if (segment != null) {
      _pausedCharOffset = _lastKnownWordStart.clamp(0, segment.content.length);
    } else {
      _pausedCharOffset = 0;
    }

    state = state.copyWith(
      status: PlaybackStatus.paused,
      isSynthesizingAudio: false,
      errorMessage: null,
    );

    final TtsAdapter tts = _tts;
    bool pausedInPlace = false;
    if (tts is ExpressiveTtsAdapter) {
      pausedInPlace = await tts.pause();
    }
    if (pausedInPlace) {
      _activeBatchEndIndex = preservedBatchEnd;
    } else {
      await _tts.stop();
    }
    await _persistProgress();
  }

  /// Resumes paused narration: uses true mid-clip resume when a Gemini audio
  /// clip is paused in-place, or resumes Android TTS from the saved substring
  /// offset with aligned highlight indices.
  Future<void> resume() async {
    if (_disposed || !state.hasActiveBook) return;
    if (state.isPlaying) return;
    if (!state.isPaused) {
      await play();
      return;
    }

    final int token = _bumpSessionToken();
    await _ensureSettingsSynced();
    if (_isStale(token)) return;

    final TtsAdapter tts = _tts;
    if (tts is ExpressiveTtsAdapter && tts.hasPausedClip) {
      _activeUtteranceToken = token;
      state = state.copyWith(
        status: PlaybackStatus.playing,
        isSynthesizingAudio: false,
        errorMessage: null,
      );
      try {
        await tts.setSpeechRate(state.effectiveRate);
        if (_isStale(token)) return;
        final bool resumed = await tts.resume();
        if (resumed) return;
      } catch (_) {
        // Fall back cleanly to re-speaking from the current segment offset.
      }
      if (_isStale(token)) return;
    }

    final int index = state.currentIndex.clamp(0, state.segments.length - 1);
    final String fullText = state.segments[index].content;
    int resumeOffset = _pausedCharOffset.clamp(0, fullText.length);
    if (resumeOffset >= fullText.length ||
        fullText.substring(resumeOffset).trim().isEmpty) {
      resumeOffset = 0;
    }

    await _speakSegmentAt(index, token: token, startOffset: resumeOffset);
  }

  Future<void> togglePlayPause() async {
    if (_disposed || !state.hasActiveBook) return;
    if (state.isPlaying) {
      await pause();
    } else if (state.isPaused) {
      await resume();
    } else {
      await play();
    }
  }

  /// Stops narration completely, clears active word highlighting, and persists
  /// reading progress.
  Future<void> stop() async {
    if (_disposed) return;

    _bumpSessionToken();
    _resetWordTracking();

    if (state.hasActiveBook) {
      state = state.copyWith(
        status: PlaybackStatus.stopped,
        activeWordStart: null,
        activeWordEnd: null,
        isSynthesizingAudio: false,
        errorMessage: null,
      );
      await _tts.stop();
      await _persistProgress();
    } else {
      state = state.copyWith(
        status: PlaybackStatus.idle,
        activeWordStart: null,
        activeWordEnd: null,
        isSynthesizingAudio: false,
        errorMessage: null,
      );
      await _tts.stop();
    }
  }

  Future<void> nextSegment() async {
    if (_disposed || !state.hasActiveBook) return;
    if (state.currentIndex + 1 >= state.segments.length) return;
    final bool shouldAutoPlay =
        state.isPlaying || state.status == PlaybackStatus.loading;
    await jumpToSegment(state.currentIndex + 1, autoPlay: shouldAutoPlay);
  }

  Future<void> previousSegment() async {
    if (_disposed || !state.hasActiveBook) return;
    final bool shouldAutoPlay =
        state.isPlaying || state.status == PlaybackStatus.loading;
    final int target = math.max(0, state.currentIndex - 1);
    await jumpToSegment(target, autoPlay: shouldAutoPlay);
  }

  /// Moves playback position to [index], canceling any running utterance or
  /// inter-segment pause, persisting progress, and optionally starting TTS.
  Future<void> jumpToSegment(int index, {bool autoPlay = false}) async {
    if (_disposed || !state.hasActiveBook) return;

    final int targetIndex = index.clamp(0, state.segments.length - 1);
    final bool wasPlayingOrPaused =
        state.isPlaying ||
        state.isPaused ||
        state.status == PlaybackStatus.loading;

    final int token = _bumpSessionToken();
    _resetWordTracking();

    await _tts.stop();
    if (_isStale(token)) return;

    if (autoPlay) {
      await _speakSegmentAt(targetIndex, token: token, startOffset: 0);
      await _persistProgress();
      return;
    }

    final NarrationMetadata metadata = await _resolveMetadataForIndex(
      targetIndex,
    );
    if (_isStale(token)) return;

    final PlaybackStatus nextStatus = wasPlayingOrPaused
        ? PlaybackStatus.paused
        : (state.status == PlaybackStatus.completed ||
                  state.status == PlaybackStatus.error
              ? PlaybackStatus.idle
              : state.status);

    state = state.copyWith(
      status: nextStatus,
      currentIndex: targetIndex,
      currentMetadata: metadata,
      activeWordStart: null,
      activeWordEnd: null,
      errorMessage: null,
      effectiveRate: _computeEffectiveRate(
        baseRate: state.baseRate,
        adaptivePacingEnabled: state.adaptivePacingEnabled,
        userRateOverride: state.userRateOverride,
        metadata: metadata,
      ),
    );

    await _persistProgress();
  }

  /// Updates the user's base speed, recomputes effective rate, and persists via
  /// [SettingsController].
  Future<void> setBaseRate(double rate) async {
    if (_disposed) return;
    final double clamped = AppLimits.clampBaseRate(rate);
    final double nextEffective = _computeEffectiveRate(
      baseRate: clamped,
      adaptivePacingEnabled: state.adaptivePacingEnabled,
      userRateOverride: state.userRateOverride,
      metadata: state.currentMetadata,
    );

    state = state.copyWith(
      baseRate: clamped,
      effectiveRate: nextEffective,
    );

    try {
      await ref
          .read(settingsControllerProvider.notifier)
          .updateBaseRate(clamped);
    } catch (_) {
      // Do not break UI controls if persistence encounters a transient error.
    }

    if (state.isPlaying) {
      try {
        await _tts.setSpeechRate(nextEffective);
      } catch (_) {}
    }
  }

  /// Toggles Adaptive Pacing on/off, recomputes effective rate, and persists
  /// via [SettingsController].
  Future<void> setAdaptivePacing(bool enabled) async {
    if (_disposed) return;
    final double nextEffective = _computeEffectiveRate(
      baseRate: state.baseRate,
      adaptivePacingEnabled: enabled,
      userRateOverride: state.userRateOverride,
      metadata: state.currentMetadata,
    );

    state = state.copyWith(
      adaptivePacingEnabled: enabled,
      effectiveRate: nextEffective,
    );

    try {
      await ref
          .read(settingsControllerProvider.notifier)
          .updateAdaptivePacing(enabled);
    } catch (_) {}

    if (state.isPlaying) {
      try {
        await _tts.setSpeechRate(nextEffective);
      } catch (_) {}
    }
  }

  /// Sets a temporary manual rate multiplier override for the current reading
  /// session without altering persistent Adaptive Pacing preferences.
  void setTemporaryRateOverride(double? multiplier) {
    if (_disposed) return;
    final double? clamped = multiplier != null
        ? AppLimits.clampRateMultiplier(multiplier)
        : null;
    final double nextEffective = _computeEffectiveRate(
      baseRate: state.baseRate,
      adaptivePacingEnabled: state.adaptivePacingEnabled,
      userRateOverride: clamped,
      metadata: state.currentMetadata,
    );

    state = state.copyWith(
      userRateOverride: clamped,
      effectiveRate: nextEffective,
    );

    if (state.isPlaying) {
      unawaited(
        _tts.setSpeechRate(nextEffective).catchError((_) {}),
      );
    }
  }

  /// Live-appends newly OCR-extracted segments for the currently loaded book
  /// without interrupting active playback, resetting `currentIndex`, or
  /// dropping cached metadata.
  void appendSegmentsIfActive(Book updatedBook, List<TextSegment> allSegments) {
    if (_disposed) return;
    if (state.book?.id != updatedBook.id) return;
    if (allSegments.length <= state.segments.length) return;
    state = state.copyWith(
      book: updatedBook,
      segments: List<TextSegment>.unmodifiable(allSegments),
    );
  }

  /// Clears cached non-AI/non-manual pacing metadata and re-runs analysis for
  /// the current segment window (used by "Coba Lagi" in the speed sheet).
  Future<void> refreshAiPacing() async {
    if (_disposed) return;
    _evictNonAiMetadata();
    if (state.aiFallbackNotice != null) {
      state = state.copyWith(aiFallbackNotice: null);
    }
    if (state.hasActiveBook) {
      await _refreshCurrentMetadata();
    }
  }

  /// Stops narration and resets state to idle if [bookId] matches the currently
  /// loaded book (invoked by LibraryController before book deletion).
  Future<void> onBookDeleted(String bookId) async {
    if (_disposed || state.book?.id != bookId) return;

    _bumpSessionToken();
    _resetWordTracking();
    _metadataCache.clear();
    _ruleBasedCacheTimestamps.clear();

    await _tts.stop();
    if (_disposed) return;

    state = PlaybackState.initial(
      baseRate: state.baseRate,
      adaptivePacingEnabled: state.adaptivePacingEnabled,
    );
  }

  // ---------------------------------------------------------------------------
  // Internal State Machine & TTS Coordination
  // ---------------------------------------------------------------------------

  Future<void> _speakSegmentAt(
    int index, {
    required int token,
    required int startOffset,
  }) async {
    if (_isStale(token) || !state.hasActiveBook) return;
    if (index < 0 || index >= state.segments.length) return;

    final TextSegment segment = state.segments[index];
    final String content = segment.content;
    final int safeOffset = startOffset.clamp(0, content.length);
    final String textToSpeak = content.substring(safeOffset).trim();

    // Skip blank segments gracefully without locking up playback.
    if (textToSpeak.isEmpty) {
      if (index + 1 < state.segments.length) {
        state = state.copyWith(currentIndex: index + 1);
        await _speakSegmentAt(index + 1, token: token, startOffset: 0);
      } else {
        await _completeBook(token);
      }
      return;
    }

    // Preserve exact alignment between content and trimmed substring if leading
    // whitespace existed right after safeOffset.
    final int leadingTrimDelta = content
        .substring(safeOffset)
        .indexOf(textToSpeak);
    int alignedOffset = safeOffset + math.max(0, leadingTrimDelta);
    int spokenLeadInLength = 0;
    String utteranceText = textToSpeak;

    if (segment.isFootnote && safeOffset == 0) {
      final ({String spokenText, int bodyOffsetInContent, int leadInLength})
      prepared = _prepareFootnoteSpeech(content);
      utteranceText = prepared.spokenText;
      alignedOffset = prepared.bodyOffsetInContent;
      spokenLeadInLength = prepared.leadInLength;
    }

    state = state.copyWith(
      status: PlaybackStatus.loading,
      currentIndex: index,
      activeWordStart: alignedOffset > 0 ? state.activeWordStart : null,
      activeWordEnd: alignedOffset > 0 ? state.activeWordEnd : null,
      errorMessage: null,
    );

    final NarrationMetadata resolvedMetadata = await _resolveMetadataForIndex(
      index,
    );
    if (_isStale(token)) return;

    final NarrationMetadata metadata = segment.isFootnote
        ? _calmFootnoteMetadata(resolvedMetadata)
        : resolvedMetadata;

    final double effectiveRate = _computeEffectiveRate(
      baseRate: state.baseRate,
      adaptivePacingEnabled: state.adaptivePacingEnabled,
      userRateOverride: state.userRateOverride,
      metadata: metadata,
    );

    final double effectivePitch = _computeEffectivePitch(metadata);

    state = state.copyWith(
      currentMetadata: metadata,
      effectiveRate: effectiveRate,
    );

    try {
      await _tts.initialize();
      if (_isStale(token)) return;

      await _tts.stop();
      if (_isStale(token)) return;

      await _tts.setVoice(_selectedVoice);
      if (_isStale(token)) return;

      await _tts.setPitch(effectivePitch);
      if (_isStale(token)) return;

      await _tts.setSpeechRate(effectiveRate);
      if (_isStale(token)) return;

      _spokenSubstringOffset = alignedOffset;
      _spokenLeadInLength = spokenLeadInLength;
      _lastKnownWordStart = alignedOffset;
      _pausedCharOffset = alignedOffset;
      _activeUtteranceToken = token;

      final TtsAdapter tts = _tts;
      if (tts is ExpressiveTtsAdapter) {
        final String? bookId = state.book?.id;
        bool playedAsBatch = false;

        // Try quota-saving multi-segment Gemini batch (1..4 segments <= 1400 chars)
        // when starting cleanly at segment offset 0.
        if (safeOffset == 0 && bookId != null && bookId.isNotEmpty) {
          final List<NarrationBatchSegment> batch = _buildGeminiBatch(index);
          if (batch.isNotEmpty) {
            final ({String? text, NarrationMood? mood}) nextBatchPrefetch =
                _resolveNextBatchPrefetch(batch.last.segmentIndex);

            _activeBatchEndIndex = batch.last.segmentIndex;
            state = state.copyWith(
              currentIndex: index,
              currentMetadata: metadata,
              effectiveRate: effectiveRate,
              errorMessage: null,
            );

            playedAsBatch = await tts.speakBatch(
              bookId: bookId,
              batch: batch,
              mood: metadata.mood,
              intensity: metadata.intensity,
              nextBatchText: nextBatchPrefetch.text,
              nextBatchMood: nextBatchPrefetch.mood,
              bookLanguage: _bookLanguage,
            );
            if (_isStale(token)) return;
          }
        }

        if (!playedAsBatch) {
          _activeBatchEndIndex = null;
          final ({String? text, NarrationMood? mood}) nextPrefetch =
              _resolveNextPrefetchTarget(index);

          state = state.copyWith(
            currentIndex: index,
            currentMetadata: metadata,
            effectiveRate: effectiveRate,
            errorMessage: null,
          );

          await tts.speak(
            utteranceText,
            bookId: bookId,
            mood: metadata.mood,
            intensity: metadata.intensity,
            nextSegmentText: nextPrefetch.text,
            nextMood: nextPrefetch.mood,
            bookLanguage: _bookLanguage,
            forceOffline: safeOffset == 0 && bookId != null && bookId.isNotEmpty,
          );
          if (_isStale(token)) return;
        }

        state = state.copyWith(
          status: PlaybackStatus.playing,
          currentIndex: state.currentIndex,
          currentMetadata: metadata,
          effectiveRate: effectiveRate,
          isSynthesizingAudio: false,
          errorMessage: null,
        );
      } else {
        _activeBatchEndIndex = null;
        state = state.copyWith(
          status: PlaybackStatus.playing,
          currentIndex: index,
          currentMetadata: metadata,
          effectiveRate: effectiveRate,
          isSynthesizingAudio: false,
          errorMessage: null,
        );

        await tts.speak(utteranceText);
        if (_isStale(token)) return;
      }

      // Pre-analyze upcoming segments in the background so transitions are instant.
      _prefetchUpcomingWindow(index + 1);
    } catch (error) {
      if (_isStale(token)) return;
      _activeUtteranceToken = null;
      _cancelPauseTimer();
      final UserFacingError mapped = ErrorMapper.toUserFacingError(
        error is AppException ? error : TtsException(error.toString()),
      );
      state = state.copyWith(
        status: PlaybackStatus.error,
        activeWordStart: null,
        activeWordEnd: null,
        isSynthesizingAudio: false,
        errorMessage: mapped.fullDescription,
      );
    }
  }

  Future<void> _onUtteranceCompleted(int token) async {
    if (_isStale(token) || !state.hasActiveBook || !state.isPlaying) return;

    _resetWordTracking();
    state = state.copyWith(activeWordStart: null, activeWordEnd: null);

    final int completedIndex = _activeBatchEndIndex != null
        ? math.max(state.currentIndex, _activeBatchEndIndex!)
        : state.currentIndex;
    _activeBatchEndIndex = null;

    int nextIndex = completedIndex + 1;
    if (!_readFootnotesAloud) {
      while (nextIndex < state.segments.length &&
          state.segments[nextIndex].isFootnote) {
        nextIndex++;
      }
    }
    if (nextIndex >= state.segments.length) {
      await _completeBook(token);
      return;
    }

    int pauseMs = _computeInterSegmentPauseMs(state.currentMetadata);
    if (state.segments[nextIndex].isFootnote) {
      pauseMs = AppLimits.clampPauseMs(
        math.max(pauseMs, _footnoteGentlePauseMs),
      );
    }
    final bool shouldContinue = await _waitInterSegmentPause(pauseMs, token);
    if (!shouldContinue || _isStale(token)) return;

    state = state.copyWith(currentIndex: nextIndex);
    await _persistProgress();
    if (_isStale(token)) return;

    await _speakSegmentAt(nextIndex, token: token, startOffset: 0);
  }

  Future<void> _completeBook(int token) async {
    if (_isStale(token) || !state.hasActiveBook) return;
    _activeUtteranceToken = null;
    _resetWordTracking();
    state = state.copyWith(
      status: PlaybackStatus.completed,
      currentIndex: state.segments.length - 1,
      activeWordStart: null,
      activeWordEnd: null,
      isSynthesizingAudio: false,
      errorMessage: null,
    );
    await _persistProgress(completed: true);
    await _tts.stop();
  }

  Future<NarrationMetadata> _resolveMetadataForIndex(int index) async {
    final List<TextSegment> segments = state.segments;
    if (index < 0 || index >= segments.length) {
      throw RangeError.index(index, segments, 'index');
    }

    final TextSegment target = segments[index];
    final NarrationMetadata? cached = _getValidCachedMetadata(target.id);
    if (cached != null) return cached;

    try {
      final StoryContextAnalyzer analyzer = ref.read(
        storyContextAnalyzerProvider,
      );
      final List<NarrationMetadata> batch = await analyzer.analyzeWindow(
        segments: segments,
        startIndex: index,
        count: _analysisWindowSize,
      );
      for (final NarrationMetadata item in batch) {
        _storeCachedMetadata(item);
      }
      final NarrationMetadata? resolved = _metadataCache[target.id];
      if (resolved != null) return resolved;
    } catch (_) {
      // Fall back gracefully to safe neutral pacing so narration never stops.
    }

    final NarrationMetadata fallback = NarrationMetadataFallback.forSegment(
      target,
    );
    _storeCachedMetadata(fallback);
    return fallback;
  }

  void _prefetchUpcomingWindow(int startIndex) {
    if (_disposed || !state.hasActiveBook) return;
    if (startIndex >= state.segments.length) return;
    if (_getValidCachedMetadata(state.segments[startIndex].id) != null) return;

    final List<TextSegment> snapshotSegments = state.segments;
    final String? bookId = state.book?.id;
    unawaited(
      Future<void>(() async {
        try {
          final StoryContextAnalyzer analyzer = ref.read(
            storyContextAnalyzerProvider,
          );
          final List<NarrationMetadata> batch = await analyzer.analyzeWindow(
            segments: snapshotSegments,
            startIndex: startIndex,
            count: _analysisWindowSize,
          );
          if (_disposed || state.book?.id != bookId) return;
          for (final NarrationMetadata item in batch) {
            _storeCachedMetadata(item);
          }
        } catch (_) {
          // Prefetch is best-effort only.
        }
      }),
    );
  }

  NarrationMetadata? _getValidCachedMetadata(String segmentId) {
    final NarrationMetadata? cached = _metadataCache[segmentId];
    if (cached == null) return null;
    if (cached.source == NarrationSource.ruleBased && _isAiEligible) {
      final DateTime? cachedAt = _ruleBasedCacheTimestamps[segmentId];
      if (cachedAt == null ||
          DateTime.now().toUtc().difference(cachedAt) >= _ruleBasedCacheTtl) {
        _metadataCache.remove(segmentId);
        _ruleBasedCacheTimestamps.remove(segmentId);
        return null;
      }
    }
    return cached;
  }

  void _storeCachedMetadata(NarrationMetadata item) {
    _metadataCache[item.segmentId] = item;
    if (item.source == NarrationSource.ruleBased) {
      _ruleBasedCacheTimestamps[item.segmentId] = DateTime.now().toUtc();
    } else {
      _ruleBasedCacheTimestamps.remove(item.segmentId);
    }
  }

  void _evictNonAiMetadata() {
    _metadataCache.removeWhere(
      (String _, NarrationMetadata meta) =>
          meta.source != NarrationSource.manual &&
          meta.source != NarrationSource.ai,
    );
    _ruleBasedCacheTimestamps.clear();
  }

  Future<void> _refreshCurrentMetadata() async {
    if (_disposed || !state.hasActiveBook) return;
    final int idx = state.currentIndex.clamp(0, state.segments.length - 1);
    final NarrationMetadata metadata = await _resolveMetadataForIndex(idx);
    if (_disposed || state.currentIndex != idx) return;
    state = state.copyWith(
      currentMetadata: metadata,
      effectiveRate: _computeEffectiveRate(
        baseRate: state.baseRate,
        adaptivePacingEnabled: state.adaptivePacingEnabled,
        userRateOverride: state.userRateOverride,
        metadata: metadata,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // TTS Callback & Interruption Wiring
  // ---------------------------------------------------------------------------

  void _wireTtsCallbacks() {
    _tts.setOnStart(() {
      final int? token = _activeUtteranceToken;
      if (_disposed || token == null || token != _sessionToken) return;
      if (state.status == PlaybackStatus.loading || state.isSynthesizingAudio) {
        state = state.copyWith(
          status: PlaybackStatus.playing,
          isSynthesizingAudio: false,
        );
      }
    });

    _tts.setOnProgress((int start, int end, String word) {
      final int? token = _activeUtteranceToken;
      if (_disposed || token == null || token != _sessionToken) return;
      if (!state.isPlaying) return;
      final TextSegment? segment = state.currentSegment;
      if (segment == null) return;

      final int maxLen = segment.content.length;
      if (_spokenLeadInLength > 0 && end <= _spokenLeadInLength) {
        // Still speaking the synthetic footnote lead-in; wait until the body
        // text begins before highlighting characters inside the segment.
        return;
      }
      final int adjustedStart = math.max(0, start - _spokenLeadInLength);
      final int adjustedEnd = math.max(
        adjustedStart,
        end - _spokenLeadInLength,
      );
      final int absStart = (_spokenSubstringOffset + adjustedStart).clamp(
        0,
        maxLen,
      );
      final int absEnd = (_spokenSubstringOffset + adjustedEnd).clamp(
        absStart,
        maxLen,
      );

      _lastKnownWordStart = absStart;
      state = state.copyWith(
        activeWordStart: absStart,
        activeWordEnd: absEnd,
      );
    });

    _tts.setOnComplete(() {
      final int? token = _activeUtteranceToken;
      if (_disposed || token == null || token != _sessionToken) return;
      if (!state.isPlaying) return;
      _activeUtteranceToken = null;
      unawaited(_onUtteranceCompleted(token));
    });

    _tts.setOnCancel(() {
      // Cancel events triggered by our own stop/pause/jump are expected and
      // safely ignored thanks to _sessionToken.
    });

    _tts.setOnError((String message) {
      final int? token = _activeUtteranceToken;
      if (_disposed || token == null || token != _sessionToken) return;
      _activeUtteranceToken = null;
      _cancelPauseTimer();
      final UserFacingError mapped = ErrorMapper.toUserFacingError(
        TtsException(message),
      );
      state = state.copyWith(
        status: PlaybackStatus.error,
        activeWordStart: null,
        activeWordEnd: null,
        errorMessage: mapped.fullDescription,
      );
    });

    _tts.setOnAudioInterruption(() {
      if (_disposed) return;
      if (state.isPlaying || state.status == PlaybackStatus.loading) {
        unawaited(pause());
      }
    });

    final TtsAdapter tts = _tts;
    if (tts is ExpressiveTtsAdapter) {
      tts.setOnSynthesisStateChanged((bool synthesizing) {
        final int? token = _activeUtteranceToken;
        if (_disposed) return;
        if (synthesizing && (token == null || token != _sessionToken)) return;
        state = state.copyWith(
          isSynthesizingAudio: synthesizing,
          status: synthesizing ? PlaybackStatus.loading : state.status,
        );
      });

      tts.setOnVoiceEngineChanged((
        VoiceEngineSource engine,
        String? fallbackNotice,
      ) {
        if (_disposed) return;
        state = state.copyWith(
          activeVoiceEngine: engine,
          voiceFallbackNotice: fallbackNotice,
        );
      });

      tts.setOnBatchProgress((
        int segmentIndex,
        int? wordStart,
        int? wordEnd,
      ) {
        final int? token = _activeUtteranceToken;
        if (_disposed || token == null || token != _sessionToken) return;
        if (!state.isPlaying) return;
        if (segmentIndex < 0 || segmentIndex >= state.segments.length) return;

        final bool indexChanged = segmentIndex != state.currentIndex;
        final TextSegment targetSeg = state.segments[segmentIndex];
        final NarrationMetadata? segMeta = _metadataCache[targetSeg.id];
        if (wordStart != null) {
          _lastKnownWordStart = wordStart;
        }
        state = state.copyWith(
          currentIndex: segmentIndex,
          currentMetadata: segMeta ?? state.currentMetadata,
          activeWordStart: wordStart,
          activeWordEnd: wordEnd,
        );
        if (indexChanged) {
          unawaited(_persistProgress());
          _prefetchUpcomingWindow(segmentIndex + 1);
        }
      });
    }
  }

  void _clearTtsCallbacks() {
    _tts.setOnStart(null);
    _tts.setOnProgress(null);
    _tts.setOnComplete(null);
    _tts.setOnCancel(null);
    _tts.setOnError(null);
    _tts.setOnAudioInterruption(null);
    final TtsAdapter tts = _tts;
    if (tts is ExpressiveTtsAdapter) {
      tts.setOnSynthesisStateChanged(null);
      tts.setOnVoiceEngineChanged(null);
      tts.setOnBatchProgress(null);
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers: Settings, Pacing Math, Tokens, Timers, Progress, Lifecycle
  // ---------------------------------------------------------------------------

  Future<void> _ensureSettingsSynced() async {
    final UserSettings? existing = ref
        .read(settingsControllerProvider)
        .valueOrNull;
    if (existing != null) {
      _syncFromUserSettings(existing);
      return;
    }
    try {
      final UserSettings loaded = await ref.read(
        settingsControllerProvider.future,
      );
      if (!_disposed) {
        _syncFromUserSettings(loaded);
      }
    } catch (_) {
      // Retain current defaults if settings cannot be loaded.
    }
  }

  void _syncFromUserSettings(UserSettings settings) {
    final bool wasAiEligible = _isAiEligible;
    final double clampedBase = AppLimits.clampBaseRate(settings.baseRate);
    _basePitch = AppLimits.clampPitch(settings.pitch);
    _selectedVoice = settings.selectedVoice;
    _readFootnotesAloud = settings.readFootnotesAloud;
    _naturalOfflineProsody = settings.naturalOfflineProsody;
    _aiAnalysisEnabled = settings.aiAnalysisEnabled;
    _aiConsentAccepted = settings.aiConsentAccepted;
    final bool isAiEligible = _isAiEligible;

    final TtsAdapter tts = _tts;
    if (tts is ExpressiveTtsAdapter) {
      unawaited(
        tts.setNaturalOfflineProsody(_naturalOfflineProsody).catchError((_) {}),
      );
    }

    final double nextEffective = _computeEffectiveRate(
      baseRate: clampedBase,
      adaptivePacingEnabled: settings.adaptivePacingEnabled,
      userRateOverride: state.userRateOverride,
      metadata: state.currentMetadata,
    );

    final bool clearAiNotice = !isAiEligible && state.aiFallbackNotice != null;
    if (state.baseRate != clampedBase ||
        state.adaptivePacingEnabled != settings.adaptivePacingEnabled ||
        state.effectiveRate != nextEffective ||
        clearAiNotice) {
      state = state.copyWith(
        baseRate: clampedBase,
        adaptivePacingEnabled: settings.adaptivePacingEnabled,
        effectiveRate: nextEffective,
        aiFallbackNotice: clearAiNotice ? null : state.aiFallbackNotice,
      );
    }

    if (!wasAiEligible && isAiEligible) {
      _evictNonAiMetadata();
      if (state.aiFallbackNotice != null) {
        state = state.copyWith(aiFallbackNotice: null);
      }
      if (state.hasActiveBook) {
        unawaited(_refreshCurrentMetadata());
      }
    }
  }

  double _computeEffectiveRate({
    required double baseRate,
    required bool adaptivePacingEnabled,
    required double? userRateOverride,
    required NarrationMetadata? metadata,
  }) {
    final double multiplier;
    if (userRateOverride != null) {
      multiplier = AppLimits.clampRateMultiplier(userRateOverride);
    } else if (adaptivePacingEnabled && metadata != null) {
      multiplier = AppLimits.clampRateMultiplier(metadata.rateMultiplier);
    } else {
      multiplier = 1.0;
    }
    return AppLimits.clampEffectiveRate(baseRate * multiplier);
  }

  double _computeEffectivePitch(NarrationMetadata? metadata) {
    if (state.adaptivePacingEnabled &&
        state.userRateOverride == null &&
        metadata?.pitchAdjustment != null) {
      return AppLimits.clampPitch(_basePitch + metadata!.pitchAdjustment!);
    }
    return AppLimits.clampPitch(_basePitch);
  }

  int _computeInterSegmentPauseMs(NarrationMetadata? metadata) {
    if (state.adaptivePacingEnabled &&
        state.userRateOverride == null &&
        metadata != null) {
      return AppLimits.clampPauseMs(metadata.pauseAfterMs);
    }
    return AppLimits.defaultPauseMs;
  }

  int _bumpSessionToken() {
    _cancelPauseTimer();
    _activeUtteranceToken = null;
    _activeBatchEndIndex = null;
    return ++_sessionToken;
  }

  bool _isStale(int token) => _disposed || token != _sessionToken;

  void _resetWordTracking() {
    _spokenSubstringOffset = 0;
    _spokenLeadInLength = 0;
    _lastKnownWordStart = 0;
    _pausedCharOffset = 0;
  }

  /// Strips a leading footnote marker (`¹`, `*`, `[1]`, `1.`, etc.) and
  /// prefixes `"Catatan kaki: "` so TTS delivers footnotes clearly while
  /// keeping word highlight indices aligned with the displayed segment text.
  ({String spokenText, int bodyOffsetInContent, int leadInLength})
  _prepareFootnoteSpeech(String content) {
    final String trimmed = content.trim();
    final int trimmedOffset = math.max(0, content.indexOf(trimmed));

    String spokenBody = trimmed;
    int bodyOffset = trimmedOffset;

    final RegExpMatch? markerMatch = _footnoteLeadingMarkerRegex.firstMatch(
      content,
    );
    if (markerMatch != null) {
      final String candidate = content.substring(markerMatch.end).trim();
      if (candidate.isNotEmpty) {
        spokenBody = candidate;
        final int relIdx = content.substring(markerMatch.end).indexOf(candidate);
        bodyOffset = markerMatch.end + math.max(0, relIdx);
      }
    }

    return (
      spokenText: '$footnoteSpokenLeadIn$spokenBody',
      bodyOffsetInContent: bodyOffset,
      leadInLength: footnoteSpokenLeadIn.length,
    );
  }

  /// Applies calm pacing and a gentle trailing pause when narrating footnotes.
  NarrationMetadata _calmFootnoteMetadata(NarrationMetadata base) {
    final MoodPacingProfile calmProfile = PacingDefaults.profileFor(
      NarrationMood.calm,
    );
    return base.copyWith(
      mood: NarrationMood.calm,
      intensity: AppLimits.clampUnitScore(calmProfile.defaultIntensity),
      rateMultiplier: AppLimits.clampRateMultiplier(calmProfile.rateMultiplier),
      pitchAdjustment: AppLimits.clampPitchAdjustment(
        calmProfile.pitchAdjustment,
      ),
      pauseAfterMs: AppLimits.clampPauseMs(
        math.max(base.pauseAfterMs, _footnoteGentlePauseMs),
      ),
    );
  }

  /// Builds a quota-saving batch of up to [AppLimits.geminiTtsBatchMaxSegments]
  /// contiguous playable segments staying within [AppLimits.geminiTtsBatchMaxChars].
  List<NarrationBatchSegment> _buildGeminiBatch(int startIndex) {
    final List<NarrationBatchSegment> items = <NarrationBatchSegment>[];
    int totalChars = 0;

    for (
      int i = startIndex;
      i < state.segments.length &&
          items.length < AppLimits.geminiTtsBatchMaxSegments;
      i++
    ) {
      final TextSegment seg = state.segments[i];
      if (seg.isFootnote && !_readFootnotesAloud && i > startIndex) {
        continue;
      }
      final String trimmed = seg.content.trim();
      if (trimmed.isEmpty) continue;

      final String spokenText;
      final int bodyOffset;
      final int leadInLen;
      if (seg.isFootnote) {
        final ({String spokenText, int bodyOffsetInContent, int leadInLength})
        prepared = _prepareFootnoteSpeech(seg.content);
        spokenText = prepared.spokenText;
        bodyOffset = prepared.bodyOffsetInContent;
        leadInLen = prepared.leadInLength;
      } else {
        spokenText = trimmed;
        bodyOffset = math.max(0, seg.content.indexOf(trimmed));
        leadInLen = 0;
      }

      final int separatorLen = items.isEmpty ? 0 : 2;
      if (items.isNotEmpty &&
          totalChars + separatorLen + spokenText.length >
              AppLimits.geminiTtsBatchMaxChars) {
        break;
      }

      items.add(
        NarrationBatchSegment(
          segmentIndex: i,
          displayContent: seg.content,
          spokenText: spokenText,
          bodyOffsetInContent: bodyOffset,
          leadInLength: leadInLen,
        ),
      );
      totalChars += separatorLen + spokenText.length;
    }

    return items;
  }

  ({String? text, NarrationMood? mood}) _resolveNextBatchPrefetch(
    int batchEndIndex,
  ) {
    int nextStart = batchEndIndex + 1;
    if (!_readFootnotesAloud) {
      while (nextStart < state.segments.length &&
          state.segments[nextStart].isFootnote) {
        nextStart++;
      }
    }
    if (nextStart >= state.segments.length) {
      return (text: null, mood: null);
    }
    final List<NarrationBatchSegment> nextBatch = _buildGeminiBatch(nextStart);
    if (nextBatch.isEmpty) {
      return (text: null, mood: null);
    }
    final String joined = nextBatch
        .map((NarrationBatchSegment s) => s.spokenText)
        .join('\n\n');
    final TextSegment firstSeg = state.segments[nextBatch.first.segmentIndex];
    final NarrationMood? mood = firstSeg.isFootnote
        ? NarrationMood.calm
        : _metadataCache[firstSeg.id]?.mood;
    return (text: joined, mood: mood);
  }

  ({String? text, NarrationMood? mood}) _resolveNextPrefetchTarget(
    int currentIndex,
  ) {
    int nextIndex = currentIndex + 1;
    if (!_readFootnotesAloud) {
      while (nextIndex < state.segments.length &&
          state.segments[nextIndex].isFootnote) {
        nextIndex++;
      }
    }
    if (nextIndex >= state.segments.length) {
      return (text: null, mood: null);
    }
    final TextSegment nextSeg = state.segments[nextIndex];
    final String trimmed = nextSeg.content.trim();
    if (trimmed.isEmpty) {
      return (text: null, mood: null);
    }
    if (nextSeg.isFootnote) {
      final ({String spokenText, int bodyOffsetInContent, int leadInLength})
      prepared = _prepareFootnoteSpeech(nextSeg.content);
      return (text: prepared.spokenText, mood: NarrationMood.calm);
    }
    return (text: trimmed, mood: _metadataCache[nextSeg.id]?.mood);
  }

  void _cancelPauseTimer() {
    _pauseTimer?.cancel();
    _pauseTimer = null;
    final Completer<void>? completer = _pauseCompleter;
    _pauseCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  Future<bool> _waitInterSegmentPause(int pauseMs, int token) async {
    if (pauseMs <= 0) {
      return !_isStale(token) && state.isPlaying;
    }
    _cancelPauseTimer();
    final Completer<void> completer = Completer<void>();
    _pauseCompleter = completer;
    _pauseTimer = Timer(Duration(milliseconds: pauseMs), () {
      if (!completer.isCompleted) {
        completer.complete();
      }
    });
    await completer.future;
    if (identical(_pauseCompleter, completer)) {
      _pauseCompleter = null;
      _pauseTimer = null;
    }
    return !_isStale(token) && state.isPlaying;
  }

  Future<void> _persistProgress({bool completed = false}) async {
    final Book? book = state.book;
    final List<TextSegment> segments = state.segments;
    if (book == null || segments.isEmpty || _disposed) return;

    final int safeIndex = state.currentIndex.clamp(0, segments.length - 1);
    final TextSegment segment = segments[safeIndex];
    final DateTime now = DateTime.now().toUtc();
    final double percent = completed
        ? 1.0
        : (safeIndex / segments.length).clamp(0.0, 1.0).toDouble();

    final ReadingProgress progress = ReadingProgress(
      id: 'progress_${book.id}',
      bookId: book.id,
      currentPage: segment.pageNumber ?? 1,
      currentSegmentId: segment.id,
      currentSegmentIndex: safeIndex,
      progressPercent: percent,
      lastOpenedAt: now,
      updatedAt: now,
    );

    try {
      await ref.read(progressDaoProvider).upsertProgress(progress);
      if (!_disposed) {
        ref.read(progressRevisionProvider.notifier).state++;
      }
    } catch (_) {
      // Never crash playback if local persistence transiently fails.
    }
  }

  void _attachLifecycleObserver() {
    try {
      final _NarrationLifecycleObserver observer = _NarrationLifecycleObserver(
        onLifecycleChanged: _handleLifecycleChanged,
      );
      WidgetsBinding.instance.addObserver(observer);
      _lifecycleObserver = observer;
    } catch (_) {
      // Safe no-op in pure Dart / ProviderContainer unit tests without binding.
      _lifecycleObserver = null;
    }
  }

  void _detachLifecycleObserver() {
    final _NarrationLifecycleObserver? observer = _lifecycleObserver;
    _lifecycleObserver = null;
    if (observer != null) {
      try {
        WidgetsBinding.instance.removeObserver(observer);
      } catch (_) {}
    }
  }

  void _handleLifecycleChanged(AppLifecycleState lifecycleState) {
    if (_disposed) return;
    switch (lifecycleState) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        // Persist latest progress while allowing background audio to continue.
        unawaited(_persistProgress());
      case AppLifecycleState.detached:
        unawaited(stop());
      case AppLifecycleState.resumed:
        break;
    }
  }
}

class _NarrationLifecycleObserver with WidgetsBindingObserver {
  _NarrationLifecycleObserver({required this.onLifecycleChanged});

  final void Function(AppLifecycleState state) onLifecycleChanged;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    onLifecycleChanged(state);
  }
}
