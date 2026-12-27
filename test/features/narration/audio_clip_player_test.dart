import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/features/narration/data/audio_clip_player.dart';

class _FakeAudioPlayer extends Fake implements AudioPlayer {
  final StreamController<void> completeController =
      StreamController<void>.broadcast();
  final StreamController<Duration> positionController =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> durationController =
      StreamController<Duration>.broadcast();
  final StreamController<AudioEvent> eventController =
      StreamController<AudioEvent>.broadcast();

  AudioContext? configuredContext;
  ReleaseMode? configuredReleaseMode;
  int stopCalls = 0;
  int releaseCalls = 0;
  int disposeCalls = 0;
  bool throwOnPlay = false;

  @override
  Stream<void> get onPlayerComplete => completeController.stream;

  @override
  Stream<Duration> get onPositionChanged => positionController.stream;

  @override
  Stream<Duration> get onDurationChanged => durationController.stream;

  @override
  Stream<AudioEvent> get eventStream => eventController.stream;

  @override
  Future<void> setAudioContext(AudioContext ctx) async {
    configuredContext = ctx;
  }

  @override
  Future<void> setReleaseMode(ReleaseMode releaseMode) async {
    configuredReleaseMode = releaseMode;
  }

  @override
  Future<void> play(
    Source source, {
    double? volume,
    double? balance,
    AudioContext? ctx,
    Duration? position,
    PlayerMode? mode,
  }) async {
    if (throwOnPlay) {
      throw StateError('Simulated MediaPlayer error (-38, 0)');
    }
  }

  @override
  Future<void> setPlaybackRate(double playbackRate) async {}

  @override
  Future<Duration?> getDuration() async => const Duration(seconds: 3);

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> release() async {
    releaseCalls++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await completeController.close();
    await positionController.close();
    await durationController.close();
    await eventController.close();
  }
}

void main() {
  group('AudioplayersClipPlayer', () {
    test(
      'configures AndroidAudioFocus.none and ReleaseMode.release to prevent audio focus deadlock',
      () async {
        final AudioContext ctx =
            AudioplayersClipPlayer.buildSpeechAudioContext();
        expect(ctx.android.audioFocus, AndroidAudioFocus.none);
        expect(ctx.android.contentType, AndroidContentType.speech);
        expect(ctx.android.usageType, AndroidUsageType.media);
        expect(ctx.android.stayAwake, isTrue);
        expect(ctx.android.isSpeakerphoneOn, isFalse);

        final _FakeAudioPlayer fakePlayer = _FakeAudioPlayer();
        final AudioplayersClipPlayer clipPlayer = AudioplayersClipPlayer(
          player: fakePlayer,
          audioSessionProvider: () =>
              Future<Never>.error(StateError('no platform audio_session')),
        );
        addTearDown(clipPlayer.dispose);

        await clipPlayer.initialize();
        expect(
          fakePlayer.configuredContext?.android.audioFocus,
          AndroidAudioFocus.none,
        );
        expect(fakePlayer.configuredReleaseMode, ReleaseMode.release);

        await clipPlayer.stop();
        expect(fakePlayer.stopCalls, 1);
        expect(fakePlayer.releaseCalls, 1);
      },
    );

    test(
      'releases player and throws TtsException without emitting _onError when playFile fails',
      () async {
        final _FakeAudioPlayer fakePlayer = _FakeAudioPlayer()
          ..throwOnPlay = true;
        final AudioplayersClipPlayer clipPlayer = AudioplayersClipPlayer(
          player: fakePlayer,
          audioSessionProvider: () =>
              Future<Never>.error(StateError('no platform audio_session')),
        );
        addTearDown(clipPlayer.dispose);

        final List<String> emittedErrors = <String>[];
        clipPlayer.setOnError(emittedErrors.add);

        await expectLater(
          clipPlayer.playFile('/tmp/corrupt.wav', playbackRate: 1.0),
          throwsA(isA<TtsException>()),
        );
        expect(fakePlayer.releaseCalls, 1);
        expect(
          emittedErrors,
          isEmpty,
          reason:
              'playFile failure must rethrow for HybridTtsAdapter fallback without tripping PlaybackStatus.error',
        );
      },
    );
  });
}
