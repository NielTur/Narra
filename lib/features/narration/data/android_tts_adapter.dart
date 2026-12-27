import 'dart:async';
import 'dart:io' show Platform;

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/core/utils/language_detector.dart';
import 'package:narra/features/narration/data/prosody_chunker.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';

/// Production [TtsAdapter] wrapping `flutter_tts` (Android `TextToSpeech`) and
/// `audio_session` for Android Audio Focus and noisy-route handling.
class AndroidTtsAdapter implements TtsAdapter {
  AndroidTtsAdapter({
    FlutterTts? flutterTts,
    Future<AudioSession> Function()? audioSessionProvider,
  }) : _flutterTts = flutterTts ?? FlutterTts(),
       _audioSessionProvider =
           audioSessionProvider ?? (() => AudioSession.instance);

  final FlutterTts _flutterTts;
  final Future<AudioSession> Function() _audioSessionProvider;

  bool _initialized = false;
  bool _disposed = false;
  Future<void>? _initializingFuture;

  AudioSession? _audioSession;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _becomingNoisySub;

  List<TtsVoiceInfo>? _cachedVoices;
  String? _selectedVoiceName;
  BookLanguage _bookLanguage = BookLanguage.indonesian;
  bool _naturalProsodyEnabled = true;

  double _logicalRate = AppLimits.defaultBaseRate;
  double _basePitch = AppLimits.defaultPitch;

  int _utteranceGeneration = 0;
  List<ProsodyChunk> _activeChunks = const <ProsodyChunk>[];
  int _activeChunkIndex = 0;
  Timer? _chunkPauseTimer;

  VoidCallback? _onStart;
  VoidCallback? _onComplete;
  VoidCallback? _onCancel;
  TtsErrorCallback? _onError;
  TtsProgressCallback? _onProgress;
  VoidCallback? _onAudioInterruption;

  @override
  Future<void> initialize() {
    if (_disposed) {
      return Future<void>.error(
        const TtsException('TTS adapter has already been disposed.'),
      );
    }
    if (_initialized) {
      return Future<void>.value();
    }
    return _initializingFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    try {
      _wireFlutterTtsHandlers();

      // Track completion via completionHandler rather than awaiting speak().
      await _flutterTts.awaitSpeakCompletion(false);

      if (!kIsWeb && Platform.isAndroid) {
        // QUEUE_FLUSH (0) guarantees previous utterances never stack up.
        try {
          await _flutterTts.setQueueMode(0);
        } catch (_) {
          // Non-fatal if engine ignores queue mode configuration.
        }
      }

      await _configureAudioSession();
      _initialized = true;
    } on MissingPluginException catch (e, st) {
      _initializingFuture = null;
      throw TtsException(
        'Text-to-Speech engine is unavailable on this device.',
        cause: e,
        stackTrace: st,
      );
    } on PlatformException catch (e, st) {
      _initializingFuture = null;
      throw TtsException(
        e.message ?? 'Failed to initialize Android Text-to-Speech.',
        cause: e,
        stackTrace: st,
      );
    } catch (e, st) {
      _initializingFuture = null;
      if (e is TtsException) rethrow;
      throw TtsException(
        'Unexpected error initializing Text-to-Speech.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  void _wireFlutterTtsHandlers() {
    _flutterTts.setStartHandler(() {
      if (_disposed) return;
      if (_activeChunkIndex == 0) {
        _onStart?.call();
      }
    });
    _flutterTts.setCompletionHandler(() {
      if (_disposed) return;
      if (_activeChunks.isNotEmpty &&
          _activeChunkIndex + 1 < _activeChunks.length) {
        final int gen = _utteranceGeneration;
        final int nextIdx = _activeChunkIndex + 1;
        final int pauseMs = _activeChunks[_activeChunkIndex].pauseAfterMs;
        _cancelChunkTimer();
        if (pauseMs <= 0) {
          unawaited(_speakChunk(nextIdx, gen));
        } else {
          _chunkPauseTimer = Timer(Duration(milliseconds: pauseMs), () {
            if (_disposed || gen != _utteranceGeneration) return;
            unawaited(_speakChunk(nextIdx, gen));
          });
        }
        return;
      }
      _activeChunks = const <ProsodyChunk>[];
      _activeChunkIndex = 0;
      _onComplete?.call();
    });
    _flutterTts.setCancelHandler(() {
      if (_disposed) return;
      _onCancel?.call();
    });
    _flutterTts.setErrorHandler((dynamic message) {
      if (_disposed) return;
      _cancelChunkTimer();
      _activeChunks = const <ProsodyChunk>[];
      _activeChunkIndex = 0;
      final String text = message?.toString().trim().isNotEmpty == true
          ? message.toString().trim()
          : 'Android Text-to-Speech playback error.';
      _onError?.call(text);
    });
    _flutterTts.setProgressHandler((
      String text,
      int start,
      int end,
      String word,
    ) {
      if (_disposed) return;
      if (_activeChunks.isNotEmpty &&
          _activeChunkIndex >= 0 &&
          _activeChunkIndex < _activeChunks.length) {
        final int offset = _activeChunks[_activeChunkIndex].startOffset;
        _onProgress?.call(offset + start, offset + end, word);
        return;
      }
      _onProgress?.call(start, end, word);
    });
  }

  Future<void> _configureAudioSession() async {
    try {
      final AudioSession session = await _audioSessionProvider();
      await session.configure(const AudioSessionConfiguration.speech());
      _audioSession = session;

      await _interruptionSub?.cancel();
      _interruptionSub = session.interruptionEventStream.listen((
        AudioInterruptionEvent event,
      ) {
        if (_disposed) return;
        if (event.begin) {
          _onAudioInterruption?.call();
        }
      });

      await _becomingNoisySub?.cancel();
      _becomingNoisySub = session.becomingNoisyEventStream.listen((_) {
        if (_disposed) return;
        _onAudioInterruption?.call();
      });
    } catch (_) {
      // On platforms without audio_session support, continue without crashing.
      _audioSession = null;
    }
  }

  @override
  Future<List<TtsVoiceInfo>> getAvailableVoices() async {
    if (_disposed) return const <TtsVoiceInfo>[];
    try {
      final dynamic raw = await _flutterTts.getVoices;
      if (raw is! List) {
        return const <TtsVoiceInfo>[];
      }
      final List<TtsVoiceInfo> parsed = <TtsVoiceInfo>[];
      final Set<String> seen = <String>{};
      for (final dynamic item in raw) {
        if (item is Map) {
          final String name = (item['name'] ?? '').toString().trim();
          final String locale = (item['locale'] ?? '').toString().trim();
          if (name.isEmpty) continue;
          final String key = '$name|$locale';
          if (seen.add(key)) {
            parsed.add(TtsVoiceInfo(name: name, locale: locale));
          }
        }
      }
      parsed.sort((TtsVoiceInfo a, TtsVoiceInfo b) {
        final int localeCmp = a.locale.compareTo(b.locale);
        return localeCmp != 0 ? localeCmp : a.name.compareTo(b.name);
      });
      _cachedVoices = List<TtsVoiceInfo>.unmodifiable(parsed);
      return _cachedVoices!;
    } catch (_) {
      return const <TtsVoiceInfo>[];
    }
  }

  @override
  Future<void> setSpeechRate(double logicalRate) async {
    if (_disposed) return;
    _logicalRate = AppLimits.clampEffectiveRate(logicalRate);
    await initialize();
    try {
      // flutter_tts 4.2.5 multiplies Android setSpeechRate by 2.0f.
      final double platformRate = AppLimits.toFlutterTtsAndroidRate(
        _logicalRate,
      );
      await _flutterTts.setSpeechRate(platformRate);
    } on MissingPluginException catch (e, st) {
      throw TtsException(
        'Text-to-Speech speech rate control is unavailable.',
        cause: e,
        stackTrace: st,
      );
    } on PlatformException catch (e, st) {
      throw TtsException(
        e.message ?? 'Failed to set speech rate.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<void> setPitch(double pitch) async {
    if (_disposed) return;
    _basePitch = AppLimits.clampPitch(pitch);
    try {
      await initialize();
      await _flutterTts.setPitch(_basePitch);
    } catch (_) {
      // Per PRD 5.4 & 12.2, pitch is optional if unsupported by TTS engine.
    }
  }

  /// Sets the detected book language so Auto voice mode (`selectedVoice == null`)
  /// picks the best available neural voice matching the book's language.
  Future<void> setBookLanguage(BookLanguage language) async {
    if (_disposed) return;
    _bookLanguage = language;
    if (_initialized && _selectedVoiceName == null) {
      await _applyAutoVoiceForLanguage(language);
    }
  }

  /// Enables or disables sentence-level micro-prosody & breath pauses.
  Future<void> setNaturalOfflineProsody(bool enabled) async {
    _naturalProsodyEnabled = enabled;
  }

  @override
  Future<void> setVoice(String? voiceName) async {
    if (_disposed) return;
    try {
      await initialize();
      final String? trimmed = voiceName?.trim();
      if (trimmed == null || trimmed.isEmpty) {
        _selectedVoiceName = null;
        await _applyAutoVoiceForLanguage(_bookLanguage);
        return;
      }

      _selectedVoiceName = trimmed;
      final List<TtsVoiceInfo> voices =
          _cachedVoices ?? await getAvailableVoices();
      TtsVoiceInfo? match;
      for (final TtsVoiceInfo voice in voices) {
        if (voice.name == trimmed) {
          match = voice;
          break;
        }
      }
      if (match != null) {
        await _flutterTts.setVoice(match.toVoiceMap());
        if (match.locale.isNotEmpty) {
          try {
            await _flutterTts.setLanguage(match.locale);
          } catch (_) {
            // Non-fatal if setLanguage is unnecessary after setVoice.
          }
        }
      }
    } catch (_) {
      // Fall back silently to device default voice if saved voice disappeared.
    }
  }

  Future<void> _applyAutoVoiceForLanguage(BookLanguage language) async {
    try {
      await _flutterTts.setLanguage(language.bcp47Locale);
    } catch (_) {}

    try {
      final List<TtsVoiceInfo> voices =
          _cachedVoices ?? await getAvailableVoices();
      final TtsVoiceInfo? best = TtsVoiceRanker.selectBestVoice(
        voices,
        language,
      );
      if (best != null) {
        await _flutterTts.setVoice(best.toVoiceMap());
        return;
      }
      try {
        await _flutterTts.clearVoice();
      } catch (_) {}
    } catch (_) {}
  }

  @override
  Future<void> speak(
    String text, {
    NarrationMood? mood,
    bool? naturalProsody,
    BookLanguage? bookLanguage,
  }) async {
    if (_disposed) return;
    final String clean = text.trim();
    if (clean.isEmpty) return;

    final int gen = ++_utteranceGeneration;
    _cancelChunkTimer();
    _activeChunks = const <ProsodyChunk>[];
    _activeChunkIndex = 0;

    await initialize();
    if (_disposed || gen != _utteranceGeneration) return;

    if (bookLanguage != null && bookLanguage != _bookLanguage) {
      _bookLanguage = bookLanguage;
    }
    if (_selectedVoiceName == null) {
      await _applyAutoVoiceForLanguage(_bookLanguage);
      if (_disposed || gen != _utteranceGeneration) return;
    }

    // Request Android Audio Focus before speaking (do not fail on non-Android).
    if (_audioSession != null) {
      try {
        final bool granted = await _audioSession!.setActive(true);
        if (!granted && !kIsWeb && Platform.isAndroid) {
          throw const TtsException(
            'Could not obtain Android audio focus for narration.',
          );
        }
      } on TtsException {
        rethrow;
      } catch (_) {
        // Ignore audio_session platform exceptions and continue speaking.
      }
    }
    if (_disposed || gen != _utteranceGeneration) return;

    final bool useProsody = naturalProsody ?? _naturalProsodyEnabled;
    if (useProsody) {
      final List<ProsodyChunk> chunks = ProsodyChunker.chunk(
        text,
        mood: mood,
      );
      if (chunks.isNotEmpty) {
        _activeChunks = chunks;
        await _speakChunk(0, gen);
        return;
      }
    }

    await _speakRaw(clean);
  }

  Future<void> _speakChunk(int chunkIndex, int gen) async {
    if (_disposed || gen != _utteranceGeneration) return;
    if (chunkIndex < 0 || chunkIndex >= _activeChunks.length) return;

    _activeChunkIndex = chunkIndex;
    final ProsodyChunk chunk = _activeChunks[chunkIndex];

    final double chunkRate = AppLimits.clampEffectiveRate(
      _logicalRate + chunk.rateDelta,
    );
    final double chunkPitch = AppLimits.clampPitch(
      _basePitch + chunk.pitchDelta,
    );

    try {
      await _flutterTts.setSpeechRate(
        AppLimits.toFlutterTtsAndroidRate(chunkRate),
      );
    } catch (_) {}
    if (_disposed || gen != _utteranceGeneration) return;

    try {
      await _flutterTts.setPitch(chunkPitch);
    } catch (_) {}
    if (_disposed || gen != _utteranceGeneration) return;

    await _speakRaw(chunk.text);
  }

  Future<void> _speakRaw(String textToSpeak) async {
    try {
      // focus: false avoids double focus negotiation with audio_session.
      final dynamic result = await _flutterTts.speak(textToSpeak, focus: false);
      if (result == 0 || result == false) {
        throw const TtsException(
          'Android Text-to-Speech engine declined the speak request.',
        );
      }
    } on TtsException {
      rethrow;
    } on MissingPluginException catch (e, st) {
      throw TtsException(
        'Text-to-Speech engine is unavailable on this device.',
        cause: e,
        stackTrace: st,
      );
    } on PlatformException catch (e, st) {
      throw TtsException(
        e.message ?? 'Failed to start Text-to-Speech playback.',
        cause: e,
        stackTrace: st,
      );
    } catch (e, st) {
      throw TtsException(
        'Unexpected error starting Text-to-Speech playback.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _utteranceGeneration++;
    _cancelChunkTimer();
    _activeChunks = const <ProsodyChunk>[];
    _activeChunkIndex = 0;
    try {
      if (_initialized) {
        await _flutterTts.stop();
      }
    } catch (_) {
      // Stop must always be safe and non-throwing.
    }
    try {
      await _audioSession?.setActive(false);
    } catch (_) {
      // Ignore audio focus release errors.
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _utteranceGeneration++;
    _cancelChunkTimer();
    _activeChunks = const <ProsodyChunk>[];
    _activeChunkIndex = 0;
    _onStart = null;
    _onComplete = null;
    _onCancel = null;
    _onError = null;
    _onProgress = null;
    _onAudioInterruption = null;

    await _interruptionSub?.cancel();
    await _becomingNoisySub?.cancel();
    _interruptionSub = null;
    _becomingNoisySub = null;

    try {
      if (_initialized) {
        await _flutterTts.stop();
      }
    } catch (_) {}
    try {
      await _audioSession?.setActive(false);
    } catch (_) {}
  }

  void _cancelChunkTimer() {
    _chunkPauseTimer?.cancel();
    _chunkPauseTimer = null;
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
}
