import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/core/utils/language_detector.dart';
import 'package:narra/features/narration/data/android_tts_adapter.dart';
import 'package:narra/features/narration/data/audio_clip_player.dart';
import 'package:narra/features/narration/data/gemini_tts_service.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/narration/domain/playback_state.dart';
import 'package:narra/features/settings/domain/user_settings.dart';

class _BatchSlice {
  const _BatchSlice({
    required this.segment,
    required this.startRatio,
    required this.endRatio,
    required this.wordSpans,
  });

  final NarrationBatchSegment segment;
  final double startRatio;
  final double endRatio;
  final List<({int start, int end, String word})> wordSpans;

  double get span => math.max(1e-6, endRatio - startRatio);
}

/// Hybrid [ExpressiveTtsAdapter] combining:
/// 1. Cache-first 100% offline Gemini WAV playback (`VoiceEngineSource.geminiOffline`)
///    from `<appSupportDir>/gemini_audio/<bookId>/` (ZERO HTTP calls even when
///    offline or during a 429 cooldown).
/// 2. Quota-saving multi-segment batching (1..4 segments / <= 1400 chars per
///    Gemini request) with proportional real-time segment & word highlight sync.
/// 3. Delayed prefetch triggered only once playback crosses `>= 65%` progress
///    (and skipped when cached or during cooldown).
/// 4. 60-second HTTP 429 cooldown circuit breaker & seamless automatic fallback
///    to natural offline [AndroidTtsAdapter] (`VoiceEngineSource.androidFallback`).
class HybridTtsAdapter implements ExpressiveTtsAdapter {
  HybridTtsAdapter({
    required TtsAdapter androidTts,
    required GeminiTtsService geminiTtsService,
    required AudioClipPlayer audioPlayer,
    required Future<UserSettings> Function() loadSettings,
  }) : _androidTts = androidTts,
       _geminiTtsService = geminiTtsService,
       _audioPlayer = audioPlayer,
       _loadSettings = loadSettings {
    _wireChildCallbacks();
  }

  static const String quotaFallbackNotice =
      'Batas kuota Gemini tercapai · memakai Android TTS alami';
  static const int _interParagraphPauseWeight = 18;
  static final RegExp _wordTokenRegex = RegExp(r'\S+');

  final TtsAdapter _androidTts;
  final GeminiTtsService _geminiTtsService;
  final AudioClipPlayer _audioPlayer;
  final Future<UserSettings> Function() _loadSettings;

  bool _disposed = false;
  int _utteranceGeneration = 0;

  bool _usingAudioClip = false;
  bool _androidActive = false;
  bool _audioClipPaused = false;
  bool _synthesizing = false;

  double _logicalRate = AppLimits.defaultBaseRate;
  double _pitch = AppLimits.defaultPitch;
  String? _selectedAndroidVoice;
  BookLanguage _bookLanguage = BookLanguage.indonesian;
  bool _naturalOfflineProsody = true;

  // Single-segment progress tracking
  String _activeSpokenText = '';
  List<({int start, int end, String word})> _activeWordSpans =
      const <({int start, int end, String word})>[];
  int _lastEmittedWordIndex = -1;

  // Multi-segment batch progress tracking
  List<_BatchSlice> _activeBatchSlices = const <_BatchSlice>[];
  int _lastBatchSegmentIndex = -1;
  int _lastBatchWordIndex = -1;

  Duration? _activeClipDuration;

  // Delayed prefetch metadata (fired only once progress >= 65%)
  String? _pendingPrefetchBookId;
  String? _pendingPrefetchText;
  String? _pendingPrefetchVoice;
  NarrationMood? _pendingPrefetchMood;
  bool _prefetchTriggered = false;

  VoidCallback? _onStart;
  VoidCallback? _onComplete;
  VoidCallback? _onCancel;
  TtsErrorCallback? _onError;
  TtsProgressCallback? _onProgress;
  VoidCallback? _onAudioInterruption;
  ValueChanged<bool>? _onSynthesisStateChanged;
  VoiceEngineCallback? _onVoiceEngineChanged;
  BatchProgressCallback? _onBatchProgress;

  @override
  bool get hasPausedClip => _usingAudioClip && _audioClipPaused;

  void _wireChildCallbacks() {
    _androidTts.setOnStart(() {
      if (_disposed || _usingAudioClip) return;
      _onStart?.call();
    });
    _androidTts.setOnComplete(() {
      if (_disposed || _usingAudioClip) return;
      _onComplete?.call();
    });
    _androidTts.setOnCancel(() {
      if (_disposed || _usingAudioClip) return;
      _onCancel?.call();
    });
    _androidTts.setOnError((String message) {
      if (_disposed || _usingAudioClip) return;
      _onError?.call(message);
    });
    _androidTts.setOnProgress((int start, int end, String word) {
      if (_disposed || _usingAudioClip) return;
      _onProgress?.call(start, end, word);
    });
    _androidTts.setOnAudioInterruption(() {
      if (_disposed || _usingAudioClip) return;
      _onAudioInterruption?.call();
    });

    _audioPlayer.setOnStart(() {
      if (_disposed || !_usingAudioClip) return;
      _onStart?.call();
    });
    _audioPlayer.setOnComplete(() {
      if (_disposed || !_usingAudioClip) return;
      _usingAudioClip = false;
      _audioClipPaused = false;
      _activeClipDuration = null;
      _activeBatchSlices = const <_BatchSlice>[];
      _clearPendingPrefetch();
      _onComplete?.call();
    });
    _audioPlayer.setOnPositionChanged((Duration position, Duration? duration) {
      if (_disposed || !_usingAudioClip || _audioClipPaused) return;
      if (duration != null && duration > Duration.zero) {
        _activeClipDuration = duration;
      }
      final Duration? total = _activeClipDuration;
      if (total == null || total.inMilliseconds <= 0) return;

      final double ratio = (position.inMilliseconds / total.inMilliseconds)
          .clamp(0.0, 1.0);
      _maybeTriggerDelayedPrefetch(ratio);

      if (_activeBatchSlices.isNotEmpty) {
        _emitBatchProgress(ratio);
      } else {
        _emitEstimatedWordProgress(ratio);
      }
    });
    _audioPlayer.setOnError((String message) {
      if (_disposed || !_usingAudioClip) return;
      _onError?.call(message);
    });
    _audioPlayer.setOnAudioInterruption(() {
      if (_disposed || !_usingAudioClip) return;
      _onAudioInterruption?.call();
    });
  }

  @override
  Future<void> initialize() async {
    if (_disposed) return;
    final UserSettings settings = await _readSettingsSafely();
    _naturalOfflineProsody = settings.naturalOfflineProsody;
    if (settings.useGeminiTts) {
      _androidActive = false;
      await _audioPlayer.initialize();
    } else {
      _androidActive = true;
      await _androidTts.initialize();
    }
  }

  @override
  Future<List<TtsVoiceInfo>> getAvailableVoices() {
    return _androidTts.getAvailableVoices();
  }

  @override
  Future<void> setBookLanguage(BookLanguage language) async {
    if (_disposed) return;
    _bookLanguage = language;
    final TtsAdapter android = _androidTts;
    if (android is AndroidTtsAdapter) {
      await android.setBookLanguage(language);
    }
  }

  @override
  Future<void> setNaturalOfflineProsody(bool enabled) async {
    if (_disposed) return;
    _naturalOfflineProsody = enabled;
    final TtsAdapter android = _androidTts;
    if (android is AndroidTtsAdapter) {
      await android.setNaturalOfflineProsody(enabled);
    }
  }

  @override
  Future<void> setSpeechRate(double logicalRate) async {
    if (_disposed) return;
    _logicalRate = AppLimits.clampEffectiveRate(logicalRate);
    if (_usingAudioClip) {
      if (!_audioClipPaused) {
        await _audioPlayer.setPlaybackRate(_logicalRate);
      }
      return;
    }
    try {
      await _androidTts.setSpeechRate(_logicalRate);
    } catch (_) {
      final UserSettings settings = await _readSettingsSafely();
      if (!settings.useGeminiTts) rethrow;
    }
  }

  @override
  Future<void> setPitch(double pitch) async {
    if (_disposed) return;
    _pitch = AppLimits.clampPitch(pitch);
    if (_usingAudioClip || !_androidActive) return;
    try {
      await _androidTts.setPitch(_pitch);
    } catch (_) {}
  }

  @override
  Future<void> setVoice(String? voiceName) async {
    if (_disposed) return;
    _selectedAndroidVoice = voiceName;
    if (_usingAudioClip || !_androidActive) return;
    try {
      await _androidTts.setVoice(voiceName);
    } catch (_) {}
  }

  @override
  Future<bool> speakBatch({
    required String bookId,
    required List<NarrationBatchSegment> batch,
    required NarrationMood mood,
    required double intensity,
    String? nextBatchText,
    NarrationMood? nextBatchMood,
    BookLanguage? bookLanguage,
  }) async {
    if (_disposed || batch.isEmpty) return false;
    if (bookLanguage != null) {
      _bookLanguage = bookLanguage;
    }

    final int gen = ++_utteranceGeneration;
    _audioClipPaused = false;
    _activeClipDuration = null;
    _clearPendingPrefetch();

    final UserSettings settings = await _readSettingsSafely();
    _naturalOfflineProsody = settings.naturalOfflineProsody;
    if (_disposed || gen != _utteranceGeneration) return true;

    if (!settings.useGeminiTts) {
      _emitVoiceEngine(VoiceEngineSource.android, null);
      return false;
    }

    final String combinedText = batch
        .map((NarrationBatchSegment s) => s.spokenText.trim())
        .where((String t) => t.isNotEmpty)
        .join('\n\n');
    if (combinedText.isEmpty) return false;

    // 1. CACHE-FIRST OFFLINE CHECK (0 HTTP calls, works even offline or in 429 cooldown!)
    final File? cachedWav = await _geminiTtsService.findCachedAudio(
      bookId: bookId,
      text: combinedText,
      voiceName: settings.geminiVoiceName,
      mood: mood,
      intensity: intensity,
    );
    if (_disposed || gen != _utteranceGeneration) return true;

    if (cachedWav != null) {
      try {
        await _playBatchClip(
          wavFile: cachedWav,
          batch: batch,
          engine: VoiceEngineSource.geminiOffline,
          gen: gen,
          bookId: bookId,
          voiceName: settings.geminiVoiceName,
          nextBatchText: nextBatchText,
          nextBatchMood: nextBatchMood,
        );
        return true;
      } catch (_) {
        // Delete corrupt/unplayable cached WAV and fall through cleanly to
        // re-synthesis or Android fallback.
        _usingAudioClip = false;
        _audioClipPaused = false;
        _activeClipDuration = null;
        _activeBatchSlices = const <_BatchSlice>[];
        _clearPendingPrefetch();
        try {
          if (await cachedWav.exists()) {
            await cachedWav.delete();
          }
        } catch (_) {}
      }
    }

    // 2. ONLINE GATE + 429 COOLDOWN CIRCUIT BREAKER
    if (!settings.aiConsentAccepted) {
      _emitVoiceEngine(VoiceEngineSource.android, null);
      return false;
    }
    if (!await _geminiTtsService.hasApiKey()) {
      _emitVoiceEngine(VoiceEngineSource.android, null);
      return false;
    }
    if (_disposed || gen != _utteranceGeneration) return true;

    if (_geminiTtsService.isInCooldown) {
      _emitVoiceEngine(
        VoiceEngineSource.androidFallback,
        quotaFallbackNotice,
      );
      return false;
    }

    // 3. ONLINE GEMINI SYNTHESIS (1 request for the whole batch)
    await _stopEnginesQuietly();
    if (_disposed || gen != _utteranceGeneration) return true;

    _setSynthesizing(true);
    _emitVoiceEngine(VoiceEngineSource.gemini, null);

    try {
      final File wavFile = await _geminiTtsService.synthesize(
        bookId: bookId,
        text: combinedText,
        voiceName: settings.geminiVoiceName,
        mood: mood,
        intensity: intensity,
      );
      if (_disposed || gen != _utteranceGeneration) {
        _setSynthesizing(false);
        return true;
      }

      await _playBatchClip(
        wavFile: wavFile,
        batch: batch,
        engine: VoiceEngineSource.gemini,
        gen: gen,
        bookId: bookId,
        voiceName: settings.geminiVoiceName,
        nextBatchText: nextBatchText,
        nextBatchMood: nextBatchMood,
      );
      return true;
    } catch (error) {
      _setSynthesizing(false);
      _usingAudioClip = false;
      _audioClipPaused = false;
      _activeClipDuration = null;
      _activeBatchSlices = const <_BatchSlice>[];
      _clearPendingPrefetch();

      if (_disposed || gen != _utteranceGeneration) return true;

      _emitVoiceEngine(
        VoiceEngineSource.androidFallback,
        _formatFallbackNotice(error),
      );
      return false;
    }
  }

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
  }) async {
    if (_disposed) return;
    final String clean = text.trim();
    if (clean.isEmpty) return;

    if (bookLanguage != null) {
      _bookLanguage = bookLanguage;
    }

    final int gen = ++_utteranceGeneration;
    _audioClipPaused = false;
    _activeClipDuration = null;
    _activeBatchSlices = const <_BatchSlice>[];
    _clearPendingPrefetch();

    final UserSettings settings = await _readSettingsSafely();
    _naturalOfflineProsody = settings.naturalOfflineProsody;
    if (_disposed || gen != _utteranceGeneration) return;

    if (forceOffline || !settings.useGeminiTts) {
      await _speakViaAndroid(
        text,
        gen: gen,
        mood: mood,
        // Preserve fallback badge/notice when NarrationController invokes
        // forceOffline right after speakBatch reported androidFallback.
        emitEngine: !forceOffline,
        engine: VoiceEngineSource.android,
        notice: null,
      );
      return;
    }

    // 1. CACHE-FIRST OFFLINE PLAYBACK (0 HTTP calls even offline or in cooldown)
    final File? cachedWav = await _geminiTtsService.findCachedAudio(
      bookId: bookId,
      text: clean,
      voiceName: settings.geminiVoiceName,
      mood: mood,
      intensity: intensity,
    );
    if (_disposed || gen != _utteranceGeneration) return;

    if (cachedWav != null) {
      try {
        await _playSingleClip(
          wavFile: cachedWav,
          cleanText: clean,
          engine: VoiceEngineSource.geminiOffline,
          gen: gen,
          bookId: bookId,
          voiceName: settings.geminiVoiceName,
          nextSegmentText: nextSegmentText,
          nextMood: nextMood,
        );
        return;
      } catch (_) {
        _usingAudioClip = false;
        _audioClipPaused = false;
        _activeClipDuration = null;
        _clearPendingPrefetch();
        try {
          if (await cachedWav.exists()) {
            await cachedWav.delete();
          }
        } catch (_) {}
      }
    }

    // 2. ONLINE GATE + 429 COOLDOWN CIRCUIT BREAKER
    if (!settings.aiConsentAccepted || !await _geminiTtsService.hasApiKey()) {
      if (_disposed || gen != _utteranceGeneration) return;
      await _speakViaAndroid(
        text,
        gen: gen,
        mood: mood,
        emitEngine: true,
        engine: VoiceEngineSource.android,
        notice: null,
      );
      return;
    }
    if (_disposed || gen != _utteranceGeneration) return;

    if (_geminiTtsService.isInCooldown) {
      await _speakViaAndroid(
        text,
        gen: gen,
        mood: mood,
        emitEngine: true,
        engine: VoiceEngineSource.androidFallback,
        notice: quotaFallbackNotice,
      );
      return;
    }

    // 3. ONLINE GEMINI SYNTHESIS
    await _stopEnginesQuietly();
    if (_disposed || gen != _utteranceGeneration) return;

    _setSynthesizing(true);
    _emitVoiceEngine(VoiceEngineSource.gemini, null);

    try {
      final File wavFile = await _geminiTtsService.synthesize(
        bookId: bookId,
        text: clean,
        voiceName: settings.geminiVoiceName,
        mood: mood,
        intensity: intensity,
      );
      if (_disposed || gen != _utteranceGeneration) {
        _setSynthesizing(false);
        return;
      }

      await _playSingleClip(
        wavFile: wavFile,
        cleanText: clean,
        engine: VoiceEngineSource.gemini,
        gen: gen,
        bookId: bookId,
        voiceName: settings.geminiVoiceName,
        nextSegmentText: nextSegmentText,
        nextMood: nextMood,
      );
    } catch (error) {
      _setSynthesizing(false);
      _usingAudioClip = false;
      _audioClipPaused = false;
      _activeClipDuration = null;
      _clearPendingPrefetch();

      if (_disposed || gen != _utteranceGeneration) return;

      await _speakViaAndroid(
        text,
        gen: gen,
        mood: mood,
        emitEngine: true,
        engine: VoiceEngineSource.androidFallback,
        notice: _formatFallbackNotice(error),
      );
    }
  }

  Future<void> _playBatchClip({
    required File wavFile,
    required List<NarrationBatchSegment> batch,
    required VoiceEngineSource engine,
    required int gen,
    required String bookId,
    required String voiceName,
    required String? nextBatchText,
    required NarrationMood? nextBatchMood,
  }) async {
    await _stopEnginesQuietly();
    if (_disposed || gen != _utteranceGeneration) {
      _setSynthesizing(false);
      return;
    }

    _activeBatchSlices = _buildBatchSlices(batch);
    _lastBatchSegmentIndex = -1;
    _lastBatchWordIndex = -1;
    _activeSpokenText = '';
    _activeWordSpans = const <({int start, int end, String word})>[];
    _activeClipDuration = null;
    _usingAudioClip = true;

    await _audioPlayer.initialize();
    if (_disposed || gen != _utteranceGeneration) {
      _usingAudioClip = false;
      _activeBatchSlices = const <_BatchSlice>[];
      _setSynthesizing(false);
      return;
    }

    _setSynthesizing(false);
    _emitVoiceEngine(engine, null);

    // Arm delayed prefetch (will fire ONLY once playback reaches >= 65%).
    _armDelayedPrefetch(
      bookId: bookId,
      text: nextBatchText,
      voiceName: voiceName,
      mood: nextBatchMood,
    );

    await _audioPlayer.playFile(wavFile.path, playbackRate: _logicalRate);
    if (_disposed || gen != _utteranceGeneration) {
      _usingAudioClip = false;
      _activeBatchSlices = const <_BatchSlice>[];
      try {
        await _audioPlayer.stop();
      } catch (_) {}
      return;
    }

    final Duration? dur = await _audioPlayer.getDuration();
    if (dur != null && dur > Duration.zero && gen == _utteranceGeneration) {
      _activeClipDuration = dur;
    }
  }

  Future<void> _playSingleClip({
    required File wavFile,
    required String cleanText,
    required VoiceEngineSource engine,
    required int gen,
    required String? bookId,
    required String voiceName,
    required String? nextSegmentText,
    required NarrationMood? nextMood,
  }) async {
    await _stopEnginesQuietly();
    if (_disposed || gen != _utteranceGeneration) {
      _setSynthesizing(false);
      return;
    }

    _activeBatchSlices = const <_BatchSlice>[];
    _activeSpokenText = cleanText;
    _activeWordSpans = _extractWordSpans(cleanText);
    _lastEmittedWordIndex = -1;
    _activeClipDuration = null;
    _usingAudioClip = true;

    await _audioPlayer.initialize();
    if (_disposed || gen != _utteranceGeneration) {
      _usingAudioClip = false;
      _setSynthesizing(false);
      return;
    }

    _setSynthesizing(false);
    _emitVoiceEngine(engine, null);

    // Arm delayed prefetch (fires only once playback reaches >= 65%).
    _armDelayedPrefetch(
      bookId: bookId,
      text: nextSegmentText,
      voiceName: voiceName,
      mood: nextMood,
    );

    await _audioPlayer.playFile(wavFile.path, playbackRate: _logicalRate);
    if (_disposed || gen != _utteranceGeneration) {
      _usingAudioClip = false;
      try {
        await _audioPlayer.stop();
      } catch (_) {}
      return;
    }

    final Duration? dur = await _audioPlayer.getDuration();
    if (dur != null && dur > Duration.zero && gen == _utteranceGeneration) {
      _activeClipDuration = dur;
    }
  }

  @override
  Future<bool> pause() async {
    if (_disposed) return false;
    if (_synthesizing) {
      _utteranceGeneration++;
      _setSynthesizing(false);
      _usingAudioClip = false;
      _audioClipPaused = false;
      _activeBatchSlices = const <_BatchSlice>[];
      _clearPendingPrefetch();
      return false;
    }
    if (_usingAudioClip && !_audioClipPaused) {
      await _audioPlayer.pause();
      _audioClipPaused = true;
      return true;
    }
    return false;
  }

  @override
  Future<bool> resume() async {
    if (_disposed) return false;
    if (_usingAudioClip && _audioClipPaused) {
      _audioClipPaused = false;
      await _audioPlayer.resume(playbackRate: _logicalRate);
      return true;
    }
    return false;
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _utteranceGeneration++;
    _setSynthesizing(false);
    _usingAudioClip = false;
    _androidActive = true;
    _audioClipPaused = false;
    _activeClipDuration = null;
    _activeBatchSlices = const <_BatchSlice>[];
    _clearPendingPrefetch();
    await _stopEnginesQuietly();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _utteranceGeneration++;
    _synthesizing = false;
    _usingAudioClip = false;
    _androidActive = true;
    _audioClipPaused = false;
    _activeBatchSlices = const <_BatchSlice>[];
    _clearPendingPrefetch();

    _onStart = null;
    _onComplete = null;
    _onCancel = null;
    _onError = null;
    _onProgress = null;
    _onAudioInterruption = null;
    _onSynthesisStateChanged = null;
    _onVoiceEngineChanged = null;
    _onBatchProgress = null;

    await Future.wait<void>(<Future<void>>[
      _audioPlayer.dispose().catchError((_) {}),
      _androidTts.dispose().catchError((_) {}),
    ]);
  }

  @override
  void setOnStart(VoidCallback? callback) => _onStart = callback;

  @override
  void setOnComplete(VoidCallback? callback) => _onComplete = callback;

  @override
  void setOnCancel(VoidCallback? callback) => _onCancel = callback;

  @override
  void setOnError(TtsErrorCallback? callback) => _onError = callback;

  @override
  void setOnProgress(TtsProgressCallback? callback) => _onProgress = callback;

  @override
  void setOnAudioInterruption(VoidCallback? callback) =>
      _onAudioInterruption = callback;

  @override
  void setOnSynthesisStateChanged(ValueChanged<bool>? callback) =>
      _onSynthesisStateChanged = callback;

  @override
  void setOnVoiceEngineChanged(VoiceEngineCallback? callback) =>
      _onVoiceEngineChanged = callback;

  @override
  void setOnBatchProgress(BatchProgressCallback? callback) =>
      _onBatchProgress = callback;

  Future<UserSettings> _readSettingsSafely() async {
    try {
      return await _loadSettings();
    } catch (_) {
      return UserSettings.defaults();
    }
  }

  Future<void> _speakViaAndroid(
    String rawText, {
    required int gen,
    required NarrationMood? mood,
    required bool emitEngine,
    required VoiceEngineSource engine,
    required String? notice,
  }) async {
    _usingAudioClip = false;
    _androidActive = true;
    _audioClipPaused = false;
    _activeClipDuration = null;
    _activeBatchSlices = const <_BatchSlice>[];
    if (emitEngine) {
      _emitVoiceEngine(engine, notice);
    }

    try {
      await _audioPlayer.stop();
    } catch (_) {}
    if (_disposed || gen != _utteranceGeneration) return;

    await _androidTts.initialize();
    if (_disposed || gen != _utteranceGeneration) return;

    final TtsAdapter android = _androidTts;
    if (android is AndroidTtsAdapter) {
      await android.setBookLanguage(_bookLanguage);
      await android.setNaturalOfflineProsody(_naturalOfflineProsody);
    }
    if (_disposed || gen != _utteranceGeneration) return;

    await _androidTts.setVoice(_selectedAndroidVoice);
    if (_disposed || gen != _utteranceGeneration) return;

    await _androidTts.setPitch(_pitch);
    if (_disposed || gen != _utteranceGeneration) return;

    await _androidTts.setSpeechRate(_logicalRate);
    if (_disposed || gen != _utteranceGeneration) return;

    if (android is AndroidTtsAdapter) {
      await android.speak(
        rawText,
        mood: mood,
        naturalProsody: _naturalOfflineProsody,
        bookLanguage: _bookLanguage,
      );
    } else {
      await _androidTts.speak(rawText.trim());
    }
  }

  Future<void> _stopEnginesQuietly() async {
    try {
      await _audioPlayer.stop();
    } catch (_) {}
    try {
      await _androidTts.stop();
    } catch (_) {}
  }

  void _setSynthesizing(bool value) {
    if (_synthesizing == value) return;
    _synthesizing = value;
    if (!_disposed) {
      _onSynthesisStateChanged?.call(value);
    }
  }

  void _emitVoiceEngine(VoiceEngineSource engine, String? notice) {
    if (_disposed) return;
    _onVoiceEngineChanged?.call(engine, notice);
  }

  void _armDelayedPrefetch({
    required String? bookId,
    required String? text,
    required String voiceName,
    required NarrationMood? mood,
  }) {
    final String? clean = text?.trim();
    if (clean == null || clean.isEmpty) {
      _clearPendingPrefetch();
      return;
    }
    _pendingPrefetchBookId = bookId;
    _pendingPrefetchText = clean;
    _pendingPrefetchVoice = voiceName;
    _pendingPrefetchMood = mood;
    _prefetchTriggered = false;
  }

  void _clearPendingPrefetch() {
    _pendingPrefetchBookId = null;
    _pendingPrefetchText = null;
    _pendingPrefetchVoice = null;
    _pendingPrefetchMood = null;
    _prefetchTriggered = false;
  }

  void _maybeTriggerDelayedPrefetch(double ratio) {
    if (_prefetchTriggered) return;
    if (ratio < AppLimits.geminiTtsPrefetchTriggerRatio) return;
    final String? nextText = _pendingPrefetchText;
    final String? nextVoice = _pendingPrefetchVoice;
    if (nextText == null || nextVoice == null) return;
    if (_geminiTtsService.isInCooldown) return;

    _prefetchTriggered = true;
    unawaited(
      _geminiTtsService.prefetch(
        bookId: _pendingPrefetchBookId,
        text: nextText,
        voiceName: nextVoice,
        mood: _pendingPrefetchMood,
      ),
    );
  }

  void _emitBatchProgress(double overallRatio) {
    if (_activeBatchSlices.isEmpty) return;

    _BatchSlice active = _activeBatchSlices.last;
    for (final _BatchSlice slice in _activeBatchSlices) {
      if (overallRatio <= slice.endRatio) {
        active = slice;
        break;
      }
    }

    final double localRatio =
        ((overallRatio - active.startRatio) / active.span).clamp(0.0, 1.0);
    final NarrationBatchSegment seg = active.segment;
    int? wordStart;
    int? wordEnd;
    int wordIdx = -1;

    if (active.wordSpans.isNotEmpty && seg.spokenText.isNotEmpty) {
      final int targetChar = (localRatio * seg.spokenText.length).round().clamp(
        0,
        seg.spokenText.length,
      );
      wordIdx = active.wordSpans.length - 1;
      for (int i = 0; i < active.wordSpans.length; i++) {
        if (targetChar <= active.wordSpans[i].end) {
          wordIdx = i;
          break;
        }
      }
      final ({int start, int end, String word}) span =
          active.wordSpans[wordIdx];
      if (seg.leadInLength == 0 || span.end > seg.leadInLength) {
        final int maxLen = seg.displayContent.length;
        final int adjStart = math.max(0, span.start - seg.leadInLength);
        final int adjEnd = math.max(adjStart, span.end - seg.leadInLength);
        wordStart = (seg.bodyOffsetInContent + adjStart).clamp(0, maxLen);
        wordEnd = (seg.bodyOffsetInContent + adjEnd).clamp(wordStart, maxLen);
      }
    }

    if (seg.segmentIndex == _lastBatchSegmentIndex &&
        wordIdx == _lastBatchWordIndex) {
      return;
    }
    _lastBatchSegmentIndex = seg.segmentIndex;
    _lastBatchWordIndex = wordIdx;
    _onBatchProgress?.call(seg.segmentIndex, wordStart, wordEnd);
  }

  void _emitEstimatedWordProgress(double fraction) {
    if (_activeWordSpans.isEmpty || _activeSpokenText.isEmpty) return;

    final int targetChar = (fraction * _activeSpokenText.length).round().clamp(
      0,
      _activeSpokenText.length,
    );

    int chosenIndex = _activeWordSpans.length - 1;
    for (int i = 0; i < _activeWordSpans.length; i++) {
      final ({int start, int end, String word}) span = _activeWordSpans[i];
      if (targetChar <= span.end) {
        chosenIndex = i;
        break;
      }
    }

    if (chosenIndex == _lastEmittedWordIndex) return;
    _lastEmittedWordIndex = chosenIndex;
    final ({int start, int end, String word}) chosen =
        _activeWordSpans[chosenIndex];
    _onProgress?.call(chosen.start, chosen.end, chosen.word);
  }

  static List<_BatchSlice> _buildBatchSlices(
    List<NarrationBatchSegment> batch,
  ) {
    final List<double> weights = <double>[
      for (int i = 0; i < batch.length; i++)
        math.max(12, batch[i].spokenText.length).toDouble() +
            (i < batch.length - 1 ? _interParagraphPauseWeight : 0),
    ];
    final double totalWeight = weights.fold<double>(
      0.0,
      (double sum, double w) => sum + w,
    );
    final double safeTotal = totalWeight > 0 ? totalWeight : 1.0;

    final List<_BatchSlice> slices = <_BatchSlice>[];
    double cursor = 0.0;
    for (int i = 0; i < batch.length; i++) {
      final double nextCursor = i == batch.length - 1
          ? 1.0
          : (cursor + weights[i] / safeTotal).clamp(cursor, 1.0);
      slices.add(
        _BatchSlice(
          segment: batch[i],
          startRatio: cursor,
          endRatio: nextCursor,
          wordSpans: _extractWordSpans(batch[i].spokenText),
        ),
      );
      cursor = nextCursor;
    }
    return slices;
  }

  static List<({int start, int end, String word})> _extractWordSpans(
    String text,
  ) {
    return _wordTokenRegex
        .allMatches(text)
        .map(
          (RegExpMatch m) => (
            start: m.start,
            end: m.end,
            word: text.substring(m.start, m.end),
          ),
        )
        .toList(growable: false);
  }

  static String _formatFallbackNotice(Object error) {
    if (error is AiAnalysisException) {
      if (error.isQuotaOrRateLimit) {
        return quotaFallbackNotice;
      }
      if (error.isTimeout) {
        return 'Gemini TTS melebihi batas waktu (timeout) · memakai Android TTS alami.';
      }
      if (error.isNetworkError) {
        return 'Koneksi internet tidak tersedia · memakai Android TTS alami.';
      }
      if (error.httpStatusCode != null) {
        return 'Gemini TTS gagal (HTTP ${error.httpStatusCode}) · memakai Android TTS alami.';
      }
    }
    return 'Gemini TTS tidak tersedia · memakai Android TTS alami.';
  }
}
