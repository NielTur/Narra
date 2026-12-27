import 'dart:async';
import 'dart:io' show Platform;

import 'package:audio_session/audio_session.dart' hide AndroidAudioFocus;
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/app_exception.dart';

/// Callback emitting playback position and known total duration of a clip.
typedef AudioPositionCallback =
    void Function(Duration position, Duration? duration);

/// Abstract local audio clip player used by `HybridTtsAdapter` to play
/// synthesized Gemini WAV files, making playback deterministic and testable.
abstract interface class AudioClipPlayer {
  Future<void> initialize();

  Future<void> playFile(String filePath, {required double playbackRate});

  Future<void> setPlaybackRate(double playbackRate);

  Future<void> pause();

  Future<void> resume({double? playbackRate});

  Future<void> stop();

  Future<Duration?> getDuration();

  Future<void> dispose();

  void setOnStart(VoidCallback? callback);

  void setOnComplete(VoidCallback? callback);

  void setOnPositionChanged(AudioPositionCallback? callback);

  void setOnError(ValueChanged<String>? callback);

  void setOnAudioInterruption(VoidCallback? callback);
}

/// Production [AudioClipPlayer] backed by `audioplayers 6.7.1` and
/// `audio_session` for Android audio focus and noisy-route handling.
class AudioplayersClipPlayer implements AudioClipPlayer {
  AudioplayersClipPlayer({
    AudioPlayer? player,
    Future<AudioSession> Function()? audioSessionProvider,
  }) : _player = player ?? AudioPlayer(),
       _audioSessionProvider =
           audioSessionProvider ?? (() => AudioSession.instance);

  final AudioPlayer _player;
  final Future<AudioSession> Function() _audioSessionProvider;

  bool _initialized = false;
  bool _disposed = false;
  Future<void>? _initializingFuture;

  AudioSession? _audioSession;
  Duration? _lastKnownDuration;

  /// Android audio context configured with [AndroidAudioFocus.none] so
  /// `audioplayers` does not request a competing `AUDIOFOCUS_GAIN` against
  /// `audio_session` (which would immediately fire `AUDIOFOCUS_LOSS` and pause
  /// narration on real Android devices).
  static AudioContext buildSpeechAudioContext() {
    return AudioContext(
      android: const AudioContextAndroid(
        isSpeakerphoneOn: false,
        stayAwake: true,
        contentType: AndroidContentType.speech,
        usageType: AndroidUsageType.media,
        audioFocus: AndroidAudioFocus.none,
      ),
    );
  }

  StreamSubscription<void>? _completeSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<AudioEvent>? _eventSub;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _becomingNoisySub;

  VoidCallback? _onStart;
  VoidCallback? _onComplete;
  AudioPositionCallback? _onPositionChanged;
  ValueChanged<String>? _onError;
  VoidCallback? _onAudioInterruption;

  @override
  Future<void> initialize() {
    if (_disposed) {
      return Future<void>.error(
        const TtsException('Audio clip player has already been disposed.'),
      );
    }
    if (_initialized) return Future<void>.value();
    return _initializingFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    try {
      await _player.setAudioContext(buildSpeechAudioContext());
      await _player.setReleaseMode(ReleaseMode.release);

      await _completeSub?.cancel();
      _completeSub = _player.onPlayerComplete.listen((_) {
        if (_disposed) return;
        unawaited(_releaseAudioFocusQuietly());
        _onComplete?.call();
      });

      await _durationSub?.cancel();
      _durationSub = _player.onDurationChanged.listen((Duration duration) {
        if (_disposed) return;
        if (duration > Duration.zero) {
          _lastKnownDuration = duration;
        }
      });

      await _positionSub?.cancel();
      _positionSub = _player.onPositionChanged.listen((Duration position) {
        if (_disposed) return;
        _onPositionChanged?.call(position, _lastKnownDuration);
      });

      await _eventSub?.cancel();
      _eventSub = _player.eventStream.listen(
        (_) {},
        onError: (Object error, StackTrace _) {
          if (_disposed) return;
          _onError?.call('Natural audio playback error: $error');
        },
      );

      await _configureAudioSession();
      _initialized = true;
    } catch (e, st) {
      _initializingFuture = null;
      throw TtsException(
        'Failed to initialize natural audio player.',
        cause: e,
        stackTrace: st,
      );
    }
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
      _audioSession = null;
    }
  }

  @override
  Future<void> playFile(
    String filePath, {
    required double playbackRate,
  }) async {
    if (_disposed) return;
    await initialize();

    if (_audioSession != null) {
      try {
        final bool granted = await _audioSession!.setActive(true);
        if (!granted && !kIsWeb && Platform.isAndroid) {
          throw const TtsException(
            'Could not obtain Android audio focus for natural narration.',
          );
        }
      } on TtsException {
        rethrow;
      } catch (_) {}
    }

    _lastKnownDuration = null;

    try {
      await _player.play(DeviceFileSource(filePath, mimeType: 'audio/wav'));

      // Per audioplayers 6.7.1 Android MediaPlayer contract, setPlaybackRate
      // MUST be invoked AFTER play() has started.
      await _applyRateSafely(playbackRate);

      try {
        final Duration? dur = await _player.getDuration();
        if (dur != null && dur > Duration.zero) {
          _lastKnownDuration = dur;
        }
      } catch (_) {}

      if (!_disposed) {
        _onStart?.call();
      }
    } catch (e, st) {
      try {
        await _player.release();
      } catch (_) {}
      await _releaseAudioFocusQuietly();
      if (e is TtsException) rethrow;
      throw TtsException(
        'Failed to play synthesized natural audio.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<void> setPlaybackRate(double playbackRate) async {
    if (_disposed || !_initialized) return;
    await _applyRateSafely(playbackRate);
  }

  @override
  Future<void> pause() async {
    if (_disposed || !_initialized) return;
    try {
      await _player.pause();
    } catch (_) {}
  }

  @override
  Future<void> resume({double? playbackRate}) async {
    if (_disposed || !_initialized) return;
    try {
      await _audioSession?.setActive(true);
    } catch (_) {}
    try {
      await _player.resume();
      // Per audioplayers 6.7.1 Android contract, setPlaybackRate AFTER resume().
      if (playbackRate != null) {
        await _applyRateSafely(playbackRate);
      }
      if (!_disposed) {
        _onStart?.call();
      }
    } catch (e, st) {
      throw TtsException(
        'Failed to resume natural audio playback.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _lastKnownDuration = null;
    try {
      if (_initialized) {
        await _player.stop();
        await _player.release();
      }
    } catch (_) {}
    await _releaseAudioFocusQuietly();
  }

  @override
  Future<Duration?> getDuration() async {
    if (_disposed || !_initialized) return _lastKnownDuration;
    try {
      final Duration? dur = await _player.getDuration();
      if (dur != null && dur > Duration.zero) {
        _lastKnownDuration = dur;
      }
    } catch (_) {}
    return _lastKnownDuration;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _onStart = null;
    _onComplete = null;
    _onPositionChanged = null;
    _onError = null;
    _onAudioInterruption = null;

    await _completeSub?.cancel();
    await _positionSub?.cancel();
    await _durationSub?.cancel();
    await _eventSub?.cancel();
    await _interruptionSub?.cancel();
    await _becomingNoisySub?.cancel();
    _completeSub = null;
    _positionSub = null;
    _durationSub = null;
    _eventSub = null;
    _interruptionSub = null;
    _becomingNoisySub = null;

    try {
      await _player.stop();
    } catch (_) {}
    try {
      await _player.dispose();
    } catch (_) {}
    await _releaseAudioFocusQuietly();
  }

  @override
  void setOnStart(VoidCallback? callback) => _onStart = callback;

  @override
  void setOnComplete(VoidCallback? callback) => _onComplete = callback;

  @override
  void setOnPositionChanged(AudioPositionCallback? callback) =>
      _onPositionChanged = callback;

  @override
  void setOnError(ValueChanged<String>? callback) => _onError = callback;

  @override
  void setOnAudioInterruption(VoidCallback? callback) =>
      _onAudioInterruption = callback;

  Future<void> _applyRateSafely(double playbackRate) async {
    final double clamped = AppLimits.clampEffectiveRate(playbackRate);
    try {
      await _player.setPlaybackRate(clamped);
    } catch (_) {
      // Non-fatal if device audio driver ignores playback rate changes.
    }
  }

  Future<void> _releaseAudioFocusQuietly() async {
    try {
      await _audioSession?.setActive(false);
    } catch (_) {}
  }
}
