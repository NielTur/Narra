import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:narra/core/services/secure_storage_service.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/data/audio_clip_player.dart';
import 'package:narra/features/narration/data/gemini_tts_service.dart';
import 'package:narra/features/narration/data/hybrid_tts_adapter.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/narration/domain/playback_state.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:narra/features/narration/presentation/now_playing_screen.dart';
import 'package:narra/features/narration/presentation/widgets/mini_player_bar.dart';
import 'package:narra/features/narration/presentation/widgets/speed_control_sheet.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeSecureStorage extends SecureStorageService {
  _FakeSecureStorage([this._key]) : super.inMemory();

  String? _key;

  @override
  Future<String?> getGeminiApiKey() async {
    final String? trimmed = _key?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  @override
  Future<void> setGeminiApiKey(String apiKey) async => _key = apiKey.trim();

  @override
  Future<void> deleteGeminiApiKey() async => _key = null;

  @override
  Future<bool> hasGeminiApiKey() async => (await getGeminiApiKey()) != null;
}

class _FakeAndroidTts implements TtsAdapter {
  final List<String> spokenTexts = <String>[];
  final List<double> rates = <double>[];
  int stopCount = 0;

  VoidCallback? _onStart;
  VoidCallback? _onComplete;
  TtsProgressCallback? _onProgress;
  VoidCallback? _onAudioInterruption;

  @override
  Future<void> initialize() async {}

  @override
  Future<List<TtsVoiceInfo>> getAvailableVoices() async =>
      const <TtsVoiceInfo>[];

  @override
  Future<void> setSpeechRate(double logicalRate) async =>
      rates.add(logicalRate);

  @override
  Future<void> setPitch(double pitch) async {}

  @override
  Future<void> setVoice(String? voiceName) async {}

  @override
  Future<void> speak(String text) async {
    spokenTexts.add(text);
    _onStart?.call();
  }

  @override
  Future<void> stop() async => stopCount++;

  @override
  Future<void> dispose() async {}

  @override
  void setOnStart(VoidCallback? callback) => _onStart = callback;

  @override
  void setOnComplete(VoidCallback? callback) => _onComplete = callback;

  @override
  void setOnCancel(VoidCallback? callback) {}

  @override
  void setOnError(TtsErrorCallback? callback) {}

  @override
  void setOnProgress(TtsProgressCallback? callback) => _onProgress = callback;

  @override
  void setOnAudioInterruption(VoidCallback? callback) =>
      _onAudioInterruption = callback;

  void emitAudioInterruption() => _onAudioInterruption?.call();

  void emitProgress(int start, int end, String word) =>
      _onProgress?.call(start, end, word);

  void emitComplete() => _onComplete?.call();
}

class _FakeAudioClipPlayer implements AudioClipPlayer {
  final List<String> playedFiles = <String>[];
  final List<double> appliedRates = <double>[];
  int pauseCount = 0;
  int resumeCount = 0;
  int stopCount = 0;
  Duration clipDuration = const Duration(seconds: 4);
  bool throwOnceOnPlay = false;

  VoidCallback? _onStart;
  VoidCallback? _onComplete;
  AudioPositionCallback? _onPositionChanged;
  VoidCallback? _onAudioInterruption;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> playFile(String filePath, {required double playbackRate}) async {
    if (throwOnceOnPlay) {
      throwOnceOnPlay = false;
      throw StateError('Corrupt cached WAV');
    }
    playedFiles.add(filePath);
    appliedRates.add(playbackRate);
    _onStart?.call();
  }

  @override
  Future<void> setPlaybackRate(double playbackRate) async {
    appliedRates.add(playbackRate);
  }

  @override
  Future<void> pause() async => pauseCount++;

  @override
  Future<void> resume({double? playbackRate}) async {
    resumeCount++;
    if (playbackRate != null) {
      appliedRates.add(playbackRate);
    }
    _onStart?.call();
  }

  @override
  Future<void> stop() async => stopCount++;

  @override
  Future<Duration?> getDuration() async => clipDuration;

  @override
  Future<void> dispose() async {}

  @override
  void setOnStart(VoidCallback? callback) => _onStart = callback;

  @override
  void setOnComplete(VoidCallback? callback) => _onComplete = callback;

  @override
  void setOnPositionChanged(AudioPositionCallback? callback) =>
      _onPositionChanged = callback;

  @override
  void setOnError(ValueChanged<String>? callback) {}

  @override
  void setOnAudioInterruption(VoidCallback? callback) =>
      _onAudioInterruption = callback;

  void emitAudioInterruption() => _onAudioInterruption?.call();

  void emitPosition(Duration position) =>
      _onPositionChanged?.call(position, clipDuration);

  void emitComplete() => _onComplete?.call();
}

void main() {
  sqfliteFfiInit();

  String validAudioResponse() {
    final Uint8List pcm = Uint8List.fromList(List<int>.filled(80, 12));
    return jsonEncode(<String, Object?>{
      'candidates': <Object?>[
        <String, Object?>{
          'content': <String, Object?>{
            'parts': <Object?>[
              <String, Object?>{
                'inlineData': <String, Object?>{
                  'mimeType': 'audio/L16;codec=pcm;rate=24000',
                  'data': base64Encode(pcm),
                },
              },
            ],
          },
        },
      ],
    });
  }

  Future<Directory> makeTempDir() async {
    final Directory dir = await Directory.systemTemp.createTemp(
      'narra_hybrid_tts_test_',
    );
    addTearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (await dir.exists()) {
        try {
          await dir.delete(recursive: true);
        } catch (_) {
          // Windows may briefly hold a temp file handle from background prefetch.
        }
      }
    });
    return dir;
  }

  group('HybridTtsAdapter', () {
    test(
      'makes zero network calls and routes to Android TTS when disabled, unconsented, or missing API key',
      () async {
        final Directory tempDir = await makeTempDir();
        int httpCalls = 0;
        final MockClient mockClient = MockClient((_) async {
          httpCalls++;
          return http.Response(validAudioResponse(), 200);
        });

        Future<void> runCase({
          required bool useGeminiTts,
          required bool consent,
          required String? apiKey,
        }) async {
          final _FakeAndroidTts android = _FakeAndroidTts();
          final _FakeAudioClipPlayer player = _FakeAudioClipPlayer();
          final List<VoiceEngineSource> engines = <VoiceEngineSource>[];

          final HybridTtsAdapter hybrid = HybridTtsAdapter(
            androidTts: android,
            audioPlayer: player,
            geminiTtsService: GeminiTtsService(
              secureStorage: _FakeSecureStorage(apiKey),
              client: mockClient,
              tempDirectoryProvider: () async => tempDir,
            ),
            loadSettings: () async => UserSettings.defaults().copyWith(
              useGeminiTts: useGeminiTts,
              aiConsentAccepted: consent,
            ),
          );
          hybrid.setOnVoiceEngineChanged((engine, _) => engines.add(engine));

          await hybrid.speak('Offline narration sentence.');
          expect(httpCalls, 0);
          expect(android.spokenTexts, <String>['Offline narration sentence.']);
          expect(player.playedFiles, isEmpty);
          expect(engines.last, VoiceEngineSource.android);
        }

        await runCase(useGeminiTts: false, consent: true, apiKey: 'key');
        await runCase(useGeminiTts: true, consent: false, apiKey: 'key');
        await runCase(useGeminiTts: true, consent: true, apiKey: null);
      },
    );

    test(
      'plays Gemini WAV clip with true pause/resume, word progress mapping, and delayed >=65% prefetch',
      () async {
        final Directory tempDir = await makeTempDir();
        final Completer<void> prefetchCompleted = Completer<void>();
        int httpCalls = 0;

        final MockClient mockClient = MockClient((http.Request req) async {
          httpCalls++;
          if (httpCalls == 2 && !prefetchCompleted.isCompleted) {
            prefetchCompleted.complete();
          }
          return http.Response(validAudioResponse(), 200);
        });

        final _FakeAndroidTts android = _FakeAndroidTts();
        final _FakeAudioClipPlayer player = _FakeAudioClipPlayer();
        final List<bool> synthStates = <bool>[];
        final List<VoiceEngineSource> engines = <VoiceEngineSource>[];
        final List<({int start, int end, String word})> words =
            <({int start, int end, String word})>[];
        int completedCount = 0;

        final HybridTtsAdapter hybrid = HybridTtsAdapter(
          androidTts: android,
          audioPlayer: player,
          geminiTtsService: GeminiTtsService(
            secureStorage: _FakeSecureStorage('valid-key'),
            client: mockClient,
            tempDirectoryProvider: () async => tempDir,
          ),
          loadSettings: () async => UserSettings.defaults().copyWith(
            useGeminiTts: true,
            aiConsentAccepted: true,
            geminiVoiceName: 'Aoede',
          ),
        );

        hybrid.setOnSynthesisStateChanged(synthStates.add);
        hybrid.setOnVoiceEngineChanged((engine, _) => engines.add(engine));
        hybrid.setOnProgress((s, e, w) => words.add((start: s, end: e, word: w)));
        hybrid.setOnComplete(() => completedCount++);

        await hybrid.setSpeechRate(1.1);
        await hybrid.speak(
          'Alpha beta gamma delta',
          mood: NarrationMood.tense,
          intensity: 0.8,
          nextSegmentText: 'Next upcoming paragraph.',
          nextMood: NarrationMood.calm,
        );

        // Prefetch MUST NOT fire immediately at 0% or 50% progress.
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(httpCalls, 1);

        player.emitPosition(const Duration(milliseconds: 100));
        player.emitPosition(const Duration(milliseconds: 2000)); // 50%
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(httpCalls, 1);

        // Crossing >= 65% triggers delayed background prefetch of next segment!
        player.emitPosition(const Duration(milliseconds: 2800)); // 70%
        await prefetchCompleted.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(milliseconds: 30));
        player.emitPosition(const Duration(milliseconds: 3900));

        expect(httpCalls, 2);
        expect(android.spokenTexts, isEmpty);
        expect(player.playedFiles.length, 1);
        expect(player.appliedRates.first, closeTo(1.1, 1e-6));
        expect(synthStates, <bool>[true, false]);
        expect(engines.last, VoiceEngineSource.gemini);

        expect(words.length, greaterThanOrEqualTo(2));
        expect(words.first.word, 'Alpha');
        expect(words.last.word, 'delta');

        // True in-place pause & resume (no extra HTTP calls!).
        expect(await hybrid.pause(), isTrue);
        expect(hybrid.hasPausedClip, isTrue);
        expect(player.pauseCount, 1);

        await hybrid.setSpeechRate(1.3);
        expect(await hybrid.resume(), isTrue);
        expect(hybrid.hasPausedClip, isFalse);
        expect(player.resumeCount, 1);
        expect(player.appliedRates.last, closeTo(1.3, 1e-6));
        expect(httpCalls, 2);

        // Clip completion forwards cleanly.
        player.emitComplete();
        expect(completedCount, 1);
      },
    );

    test(
      'automatically falls back to Android TTS without stopping on HTTP 429 and offline SocketException',
      () async {
        final Directory tempDir = await makeTempDir();
        const String secretKey = 'SUPER-SECRET-KEY';

        Future<void> verifyFallback(MockClient client, String expectedHint) async {
          final _FakeAndroidTts android = _FakeAndroidTts();
          final _FakeAudioClipPlayer player = _FakeAudioClipPlayer();
          VoiceEngineSource? lastEngine;
          String? lastNotice;

          final HybridTtsAdapter hybrid = HybridTtsAdapter(
            androidTts: android,
            audioPlayer: player,
            geminiTtsService: GeminiTtsService(
              secureStorage: _FakeSecureStorage(secretKey),
              client: client,
              tempDirectoryProvider: () async => tempDir,
            ),
            loadSettings: () async => UserSettings.defaults().copyWith(
              useGeminiTts: true,
              aiConsentAccepted: true,
            ),
          );
          hybrid.setOnVoiceEngineChanged((engine, notice) {
            lastEngine = engine;
            lastNotice = notice;
          });

          await hybrid.setSpeechRate(1.15);
          await hybrid.speak('Fallback must keep reading seamlessly.');

          expect(player.playedFiles, isEmpty);
          expect(
            android.spokenTexts,
            <String>['Fallback must keep reading seamlessly.'],
          );
          expect(android.rates.last, closeTo(1.15, 1e-6));
          expect(lastEngine, VoiceEngineSource.androidFallback);
          expect(lastNotice, isNotNull);
          expect(lastNotice, contains(expectedHint));
          expect(lastNotice, isNot(contains(secretKey)));
        }

        await verifyFallback(
          MockClient((_) async => http.Response('quota', 429)),
          'kuota',
        );
        await verifyFallback(
          MockClient((_) async => throw const SocketException('offline')),
          'internet',
        );
        await verifyFallback(
          MockClient((_) async => http.Response('bad request', 400)),
          'HTTP 400',
        );
      },
    );

    test(
      'distinguishes timeout notice, deletes corrupt cached WAV on playback error, and gates audio interruptions by active engine',
      () async {
        final Directory tempDir = await makeTempDir();
        final _FakeAndroidTts android = _FakeAndroidTts();
        final _FakeAudioClipPlayer player = _FakeAudioClipPlayer();

        // 1. Timeout produces distinct timeout notice (not offline).
        String? timeoutNotice;
        final HybridTtsAdapter timeoutHybrid = HybridTtsAdapter(
          androidTts: android,
          audioPlayer: player,
          geminiTtsService: GeminiTtsService(
            secureStorage: _FakeSecureStorage('valid-key'),
            requestTimeout: const Duration(milliseconds: 40),
            tempDirectoryProvider: () async => tempDir,
            client: MockClient((_) async {
              await Future<void>.delayed(const Duration(milliseconds: 200));
              return http.Response(validAudioResponse(), 200);
            }),
          ),
          loadSettings: () async => UserSettings.defaults().copyWith(
            useGeminiTts: true,
            aiConsentAccepted: true,
          ),
        );
        timeoutHybrid.setOnVoiceEngineChanged((_, String? notice) {
          timeoutNotice = notice;
        });
        await timeoutHybrid.speak('Slow timeout paragraph.');
        expect(timeoutNotice, contains('timeout'));

        // 2. Corrupt cached WAV is deleted when playFile throws, and re-synthesized cleanly.
        int synthCalls = 0;
        final GeminiTtsService ttsService = GeminiTtsService(
          secureStorage: _FakeSecureStorage('valid-key'),
          tempDirectoryProvider: () async => tempDir,
          client: MockClient((_) async {
            synthCalls++;
            return http.Response(validAudioResponse(), 200);
          }),
        );
        final File cached = await ttsService.synthesize(
          text: 'Corrupt cache test sentence.',
          voiceName: 'Aoede',
          mood: NarrationMood.calm,
        );
        expect(synthCalls, 1);
        expect(await cached.exists(), isTrue);

        final _FakeAndroidTts android2 = _FakeAndroidTts();
        final _FakeAudioClipPlayer player2 = _FakeAudioClipPlayer()
          ..throwOnceOnPlay = true;
        int interruptionCount = 0;
        final HybridTtsAdapter hybrid2 = HybridTtsAdapter(
          androidTts: android2,
          audioPlayer: player2,
          geminiTtsService: ttsService,
          loadSettings: () async => UserSettings.defaults().copyWith(
            useGeminiTts: true,
            aiConsentAccepted: true,
            geminiVoiceName: 'Aoede',
          ),
        );
        hybrid2.setOnAudioInterruption(() => interruptionCount++);

        await hybrid2.speak(
          'Corrupt cache test sentence.',
          mood: NarrationMood.calm,
        );
        // Corrupt cached WAV was deleted and re-synthesized once -> played cleanly!
        expect(synthCalls, 2);
        expect(player2.playedFiles.length, 1);

        // While playing audio clip, Android TTS interruption is ignored and audioPlayer interruption fires once.
        android2.emitAudioInterruption();
        expect(interruptionCount, 0);
        player2.emitAudioInterruption();
        expect(interruptionCount, 1);
      },
    );

    test(
      'plays cached Gemini audio 100% offline as geminiOffline (0 HTTP) even when offline or in 429 cooldown',
      () async {
        final Directory vaultDir = await makeTempDir();
        final FileVaultService vault = FileVaultService(
          supportDirectoryProvider: () async => vaultDir,
        );
        DateTime fakeNow = DateTime.utc(2026, 12, 24, 9, 10, 0);
        int httpCalls = 0;
        bool simulateOffline = false;
        bool simulate429 = false;

        final GeminiTtsService ttsService = GeminiTtsService(
          secureStorage: _FakeSecureStorage('valid-key'),
          fileVaultService: vault,
          clock: () => fakeNow,
          client: MockClient((_) async {
            httpCalls++;
            if (simulateOffline) {
              throw const SocketException('offline');
            }
            if (simulate429) {
              return http.Response('quota', 429);
            }
            return http.Response(validAudioResponse(), 200);
          }),
        );

        // Pre-populate persistent vault WAV for book-offline-1.
        await ttsService.synthesize(
          bookId: 'book-offline-1',
          text: 'Kalimat tersimpan di vault lokal.',
          voiceName: 'Aoede',
          mood: NarrationMood.calm,
          intensity: 0.5,
        );
        expect(httpCalls, 1);

        final _FakeAndroidTts android = _FakeAndroidTts();
        final _FakeAudioClipPlayer player = _FakeAudioClipPlayer();
        final List<VoiceEngineSource> engines = <VoiceEngineSource>[];
        String? lastNotice;

        final HybridTtsAdapter hybrid = HybridTtsAdapter(
          androidTts: android,
          audioPlayer: player,
          geminiTtsService: ttsService,
          loadSettings: () async => UserSettings.defaults().copyWith(
            useGeminiTts: true,
            aiConsentAccepted: true,
            geminiVoiceName: 'Aoede',
          ),
        );
        hybrid.setOnVoiceEngineChanged((engine, notice) {
          engines.add(engine);
          lastNotice = notice;
        });

        // 1. Trigger 429 cooldown on an uncached segment -> instant fallback.
        simulate429 = true;
        await hybrid.speak(
          'Uncached segment triggering 429.',
          bookId: 'book-offline-1',
          mood: NarrationMood.tense,
          intensity: 0.8,
        );
        expect(httpCalls, 2);
        expect(ttsService.isInCooldown, isTrue);
        expect(engines.last, VoiceEngineSource.androidFallback);
        expect(lastNotice, HybridTtsAdapter.quotaFallbackNotice);

        // 2. Another uncached segment within 60s skips HTTP completely!
        await hybrid.speak(
          'Another uncached segment during cooldown.',
          bookId: 'book-offline-1',
          mood: NarrationMood.tense,
          intensity: 0.8,
        );
        expect(httpCalls, 2);
        expect(engines.last, VoiceEngineSource.androidFallback);

        // 3. Cached segment plays 100% OFFLINE as geminiOffline even during
        //    429 cooldown AND while offline (0 extra HTTP calls!).
        simulateOffline = true;
        await hybrid.speak(
          'Kalimat tersimpan di vault lokal.',
          bookId: 'book-offline-1',
          mood: NarrationMood.calm,
          intensity: 0.5,
        );
        expect(httpCalls, 2);
        expect(engines.last, VoiceEngineSource.geminiOffline);
        expect(player.playedFiles.length, 1);
      },
    );

    test(
      'NarrationController batches up to 3 segments into 1 Gemini request, syncs currentIndex across batch, delays prefetch to >=65%, and continues seamlessly',
      () async {
        final Directory vaultDir = await makeTempDir();
        final FileVaultService vault = FileVaultService(
          supportDirectoryProvider: () async => vaultDir,
        );
        final AppDatabase db = AppDatabase(
          databaseFactory: databaseFactoryFfi,
          inMemory: true,
        );
        await db.database;
        addTearDown(db.close);

        final DateTime now = DateTime.utc(2026, 12, 24, 9, 20, 0);
        final Book book = Book(
          id: 'book-batch-1',
          title: 'Novel Batch',
          author: 'Penulis',
          sourceUri: 'content://test/batch.pdf',
          localPath: '/vault/batch.pdf',
          fileName: 'batch.pdf',
          fileSize: 4096,
          pageCount: 3,
          segmentCount: 6,
          importStatus: BookImportStatus.ready,
          createdAt: now,
          updatedAt: now,
        );
        final List<TextSegment> segments = <TextSegment>[
          for (int i = 0; i < 6; i++)
            TextSegment(
              id: 'b-seg-$i',
              bookId: book.id,
              sequenceNo: i,
              pageNumber: (i ~/ 2) + 1,
              paragraphIndex: i,
              content: 'Paragraf nomor $i dengan cerita menarik di malam hari.',
              charCount: 53,
              createdAt: now,
            ),
        ];
        await BookDao(db).insertBook(book);
        await SegmentDao(db).insertSegmentsBatch(segments);

        int httpCalls = 0;
        final List<String> requestedPrompts = <String>[];
        final Completer<void> secondBatchPrefetched = Completer<void>();

        final _FakeAndroidTts android = _FakeAndroidTts();
        final _FakeAudioClipPlayer player = _FakeAudioClipPlayer()
          ..clipDuration = const Duration(seconds: 10);

        final HybridTtsAdapter hybrid = HybridTtsAdapter(
          androidTts: android,
          audioPlayer: player,
          geminiTtsService: GeminiTtsService(
            secureStorage: _FakeSecureStorage('valid-key'),
            fileVaultService: vault,
            client: MockClient((http.Request req) async {
              httpCalls++;
              requestedPrompts.add(req.body);
              if (httpCalls == 2 && !secondBatchPrefetched.isCompleted) {
                secondBatchPrefetched.complete();
              }
              return http.Response(validAudioResponse(), 200);
            }),
          ),
          loadSettings: () async => UserSettings.defaults(updatedAt: now)
              .copyWith(useGeminiTts: true, aiConsentAccepted: true),
        );

        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(db),
            ttsAdapterProvider.overrideWithValue(hybrid),
          ],
        );
        addTearDown(container.dispose);

        final NarrationController controller = container.read(
          narrationControllerProvider.notifier,
        );
        await controller.loadBook(book, segments, autoPlay: true);

        // 1 single HTTP request for segments 0..2!
        expect(httpCalls, 1);
        expect(requestedPrompts.first, contains('Paragraf nomor 0'));
        expect(requestedPrompts.first, contains('Paragraf nomor 2'));
        expect(requestedPrompts.first, isNot(contains('Paragraf nomor 3')));

        // At 10% -> seg 0, at 50% -> seg 1 (still NO prefetch!).
        player.emitPosition(const Duration(seconds: 1));
        expect(container.read(narrationControllerProvider).currentIndex, 0);
        player.emitPosition(const Duration(seconds: 5));
        expect(container.read(narrationControllerProvider).currentIndex, 1);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(httpCalls, 1);

        // Crossing 65% (8.5s = 85%) -> advances to seg 2 AND prefetches batch 3..5!
        player.emitPosition(const Duration(milliseconds: 8500));
        expect(container.read(narrationControllerProvider).currentIndex, 2);
        expect(
          container.read(narrationControllerProvider).activeWordStart,
          isNotNull,
        );
        await secondBatchPrefetched.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(httpCalls, 2);
        expect(requestedPrompts[1], contains('Paragraf nomor 3'));
        expect(requestedPrompts[1], contains('Paragraf nomor 5'));

        // Pause & resume mid-batch preserves batch end index!
        await controller.pause();
        expect(player.pauseCount, 1);
        await controller.resume();
        expect(player.resumeCount, 1);

        // Complete batch 0..2 -> automatically continues at segment 3 using
        // the prefetched offline WAV (VoiceEngineSource.geminiOffline, 0 new HTTP)!
        player.emitComplete();
        await Future<void>.delayed(const Duration(milliseconds: 600));

        final PlaybackState afterBatch = container.read(
          narrationControllerProvider,
        );
        expect(afterBatch.currentIndex, 3);
        expect(afterBatch.isPlaying, isTrue);
        expect(afterBatch.activeVoiceEngine, VoiceEngineSource.geminiOffline);
        expect(httpCalls, 2);
      },
    );

    test(
      'canceling via stop() or pause() during Gemini synthesis prevents stale audio from ever playing',
      () async {
        final Directory tempDir = await makeTempDir();
        final Completer<http.Response> pendingResponse =
            Completer<http.Response>();

        final _FakeAndroidTts android = _FakeAndroidTts();
        final _FakeAudioClipPlayer player = _FakeAudioClipPlayer();
        final List<bool> synthStates = <bool>[];

        final HybridTtsAdapter hybrid = HybridTtsAdapter(
          androidTts: android,
          audioPlayer: player,
          geminiTtsService: GeminiTtsService(
            secureStorage: _FakeSecureStorage('valid-key'),
            client: MockClient((_) => pendingResponse.future),
            tempDirectoryProvider: () async => tempDir,
          ),
          loadSettings: () async => UserSettings.defaults().copyWith(
            useGeminiTts: true,
            aiConsentAccepted: true,
          ),
        );
        hybrid.setOnSynthesisStateChanged(synthStates.add);

        final Future<void> speakFuture = hybrid.speak(
          'Long sentence canceled mid-download.',
        );
        // Yield so speak() enters the synthesis phase.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(synthStates, contains(true));

        // User presses Stop before download resolves.
        await hybrid.stop();
        expect(synthStates.last, isFalse);

        // Download eventually completes late -> MUST NOT play!
        pendingResponse.complete(http.Response(validAudioResponse(), 200));
        await speakFuture;

        expect(player.playedFiles, isEmpty);
        expect(android.spokenTexts, isEmpty);
      },
    );

    test(
      'NarrationController integrates with HybridTtsAdapter for true pause/resume and fallback state',
      () async {
        final Directory tempDir = await makeTempDir();
        final AppDatabase db = AppDatabase(
          databaseFactory: databaseFactoryFfi,
          inMemory: true,
        );
        await db.database;
        addTearDown(db.close);

        final DateTime now = DateTime.utc(2026, 12, 23, 20, 15, 0);
        final Book book = Book(
          id: 'book-nat-1',
          title: 'Kisah Nusantara',
          author: 'Penulis Uji',
          sourceUri: 'content://test/nat.pdf',
          localPath: '/vault/nat.pdf',
          fileName: 'nat.pdf',
          fileSize: 4096,
          pageCount: 2,
          segmentCount: 2,
          importStatus: BookImportStatus.ready,
          createdAt: now,
          updatedAt: now,
        );
        final List<TextSegment> segments = <TextSegment>[
          TextSegment(
            id: 'nat-seg-0',
            bookId: book.id,
            sequenceNo: 0,
            pageNumber: 1,
            paragraphIndex: 0,
            content: 'Angin malam berhembus pelan di beranda rumah tua.',
            charCount: 49,
            createdAt: now,
          ),
          TextSegment(
            id: 'nat-seg-1',
            bookId: book.id,
            sequenceNo: 1,
            pageNumber: 1,
            paragraphIndex: 1,
            content: 'Suara langkah terdengar mendekat dari kejauhan.',
            charCount: 47,
            createdAt: now,
          ),
        ];
        await BookDao(db).insertBook(book);
        await SegmentDao(db).insertSegmentsBatch(segments);

        final _FakeAndroidTts android = _FakeAndroidTts();
        final _FakeAudioClipPlayer player = _FakeAudioClipPlayer();
        bool failNextGemini = false;
        final HybridTtsAdapter hybrid = HybridTtsAdapter(
          androidTts: android,
          audioPlayer: player,
          geminiTtsService: GeminiTtsService(
            secureStorage: _FakeSecureStorage('valid-key'),
            client: MockClient((_) async {
              if (failNextGemini) {
                return http.Response('quota', 429);
              }
              return http.Response(validAudioResponse(), 200);
            }),
            tempDirectoryProvider: () async => tempDir,
          ),
          loadSettings: () async => UserSettings.defaults(updatedAt: now)
              .copyWith(useGeminiTts: true, aiConsentAccepted: true),
        );

        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(db),
            ttsAdapterProvider.overrideWithValue(hybrid),
          ],
        );
        addTearDown(container.dispose);

        final NarrationController controller = container.read(
          narrationControllerProvider.notifier,
        );
        await controller.loadBook(book, segments, autoPlay: true);

        final PlaybackState playing = container.read(
          narrationControllerProvider,
        );
        expect(playing.isPlaying, isTrue);
        expect(playing.activeVoiceEngine, VoiceEngineSource.gemini);
        expect(playing.isSynthesizingAudio, isFalse);

        // True pause + resume through NarrationController keeps Gemini clip intact.
        await controller.pause();
        expect(player.pauseCount, 1);
        expect(
          container.read(narrationControllerProvider).isPaused,
          isTrue,
        );

        await controller.resume();
        expect(player.resumeCount, 1);
        expect(
          container.read(narrationControllerProvider).isPlaying,
          isTrue,
        );

        // Next segment hits HTTP 429 -> seamless fallback to Android TTS.
        failNextGemini = true;
        await controller.nextSegment();
        final PlaybackState fallbackState = container.read(
          narrationControllerProvider,
        );
        expect(fallbackState.isPlaying, isTrue);
        expect(
          fallbackState.activeVoiceEngine,
          VoiceEngineSource.androidFallback,
        );
        expect(fallbackState.voiceFallbackNotice, isNotNull);
        expect(
          android.spokenTexts,
          contains('Suara langkah terdengar mendekat dari kejauhan.'),
        );
      },
    );

    testWidgets(
      'NowPlayingScreen, MiniPlayerBar, and SpeedControlSheet render voice engine badges cleanly at 360x640',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final DateTime now = DateTime.utc(2026, 12, 23, 20, 15, 0);
        final Book book = Book(
          id: 'book-ui-1',
          title: 'Kisah Nusantara Panjang Untuk Uji Tata Letak',
          author: 'Penulis Uji',
          sourceUri: 'content://test/ui.pdf',
          localPath: '/vault/ui.pdf',
          fileName: 'ui.pdf',
          fileSize: 4096,
          pageCount: 2,
          segmentCount: 1,
          importStatus: BookImportStatus.ready,
          createdAt: now,
          updatedAt: now,
        );
        final TextSegment seg = TextSegment(
          id: 'ui-seg-0',
          bookId: book.id,
          sequenceNo: 0,
          pageNumber: 1,
          paragraphIndex: 0,
          content: 'Angin malam berhembus pelan di beranda rumah tua.',
          charCount: 49,
          createdAt: now,
        );

        final PlaybackState geminiState = PlaybackState(
          status: PlaybackStatus.playing,
          book: book,
          segments: <TextSegment>[seg],
          currentIndex: 0,
          activeVoiceEngine: VoiceEngineSource.gemini,
          isSynthesizingAudio: false,
        );

        final _FixedPlaybackController controller = _FixedPlaybackController(
          geminiState,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              narrationControllerProvider.overrideWith(() => controller),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: NowPlayingScreen(),
                bottomNavigationBar: MiniPlayerBar(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Gemini Natural'), findsWidgets);
        expect(tester.takeException(), isNull);

        unawaited(
          SpeedControlSheet.show(
            tester.element(find.byType(NowPlayingScreen)),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Mesin Suara: Gemini Natural'), findsWidgets);
        expect(tester.takeException(), isNull);
        Navigator.of(tester.element(find.byType(SpeedControlSheet))).pop();
        await tester.pumpAndSettle();

        // Fallback Offline badge + notice renders cleanly at 360x640.
        controller.setTestState(
          geminiState.copyWith(
            activeVoiceEngine: VoiceEngineSource.androidFallback,
            voiceFallbackNotice:
                'Koneksi internet tidak tersedia · Otomatis beralih ke Android TTS offline.',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Fallback Offline'), findsWidgets);
        expect(tester.takeException(), isNull);

        // Gemini Offline badge renders cleanly at 360x640.
        controller.setTestState(
          geminiState.copyWith(
            activeVoiceEngine: VoiceEngineSource.geminiOffline,
            voiceFallbackNotice: null,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Gemini Offline'), findsWidgets);
        expect(tester.takeException(), isNull);

        // Synthesizing state shows "Menyiapkan suara natural..." cleanly.
        controller.setTestState(
          geminiState.copyWith(
            status: PlaybackStatus.loading,
            isSynthesizingAudio: true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          find.textContaining('Menyiapkan suara natural...'),
          findsWidgets,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _FixedPlaybackController extends NarrationController {
  _FixedPlaybackController(this._fixedState);

  final PlaybackState _fixedState;

  @override
  PlaybackState build() => _fixedState;

  void setTestState(PlaybackState next) {
    state = next;
  }
}
