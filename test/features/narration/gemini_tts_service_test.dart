import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:narra/core/services/secure_storage_service.dart';
import 'package:narra/features/narration/data/gemini_tts_service.dart';
import 'package:narra/features/narration/data/wav_encoder.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';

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
  Future<void> setGeminiApiKey(String apiKey) async {
    final String trimmed = apiKey.trim();
    _key = trimmed.isEmpty ? null : trimmed;
  }

  @override
  Future<void> deleteGeminiApiKey() async {
    _key = null;
  }

  @override
  Future<bool> hasGeminiApiKey() async {
    final String? k = await getGeminiApiKey();
    return k != null && k.isNotEmpty;
  }
}

void main() {
  String buildAudioResponse({
    required Uint8List audioBytes,
    String mimeType = 'audio/L16;codec=pcm;rate=24000',
  }) {
    return jsonEncode(<String, Object?>{
      'candidates': <Object?>[
        <String, Object?>{
          'content': <String, Object?>{
            'role': 'model',
            'parts': <Object?>[
              <String, Object?>{
                'inlineData': <String, Object?>{
                  'mimeType': mimeType,
                  'data': base64Encode(audioBytes),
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
      'narra_gemini_tts_test_',
    );
    addTearDown(() async {
      if (await dir.exists()) {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }
    });
    return dir;
  }

  group('GeminiTtsService', () {
    test(
      'sends AUDIO speechConfig with verbatim text and speechMetadata.style, handles WAV/PCM, and reuses disk cache',
      () async {
        expect(GeminiTtsService.defaultModel, 'gemini-3.8-flash-lite-tts');
        final Directory tempDir = await makeTempDir();
        final Uint8List rawPcm = Uint8List.fromList(
          List<int>.generate(120, (int i) => i % 256),
        );

        int calls = 0;
        http.Request? captured;
        final MockClient mockClient = MockClient((http.Request request) async {
          calls++;
          captured = request;
          return http.Response(
            buildAudioResponse(
              audioBytes: rawPcm,
              mimeType: 'audio/L16;codec=pcm;rate=24000',
            ),
            200,
          );
        });

        final GeminiTtsService service = GeminiTtsService(
          secureStorage: _FakeSecureStorage('secret-tts-key-999'),
          client: mockClient,
          tempDirectoryProvider: () async => tempDir,
        );

        final File firstFile = await service.synthesize(
          text: '  Langkah kaki terdengar pelan di lorong gelap itu.  ',
          voiceName: 'Charon',
          mood: NarrationMood.tense,
          intensity: 0.85,
        );

        expect(calls, 1);
        expect(await firstFile.exists(), isTrue);
        final Uint8List savedBytes = await firstFile.readAsBytes();
        expect(WavEncoder.hasRiffHeader(savedBytes), isTrue);
        expect(savedBytes.length, WavEncoder.wavHeaderBytes + rawPcm.length);

        expect(captured, isNotNull);
        expect(captured!.method, 'POST');
        expect(captured!.url.host, GeminiTtsService.apiHost);
        expect(
          captured!.url.path,
          '/v1beta/models/gemini-3.8-flash-lite-tts:generateContent',
        );
        expect(captured!.url.queryParameters, isEmpty);
        expect(captured!.headers['x-goog-api-key'], 'secret-tts-key-999');

        final Map<String, Object?> body =
            jsonDecode(captured!.body) as Map<String, Object?>;
        final Map<String, Object?> genConfig =
            body['generationConfig']! as Map<String, Object?>;
        expect(genConfig['responseModalities'], <String>['AUDIO']);
        final Map<String, Object?> speechConfig =
            genConfig['speechConfig']! as Map<String, Object?>;
        final Map<String, Object?> voiceConfig =
            speechConfig['voiceConfig']! as Map<String, Object?>;
        final Map<String, Object?> prebuilt =
            voiceConfig['prebuiltVoiceConfig']! as Map<String, Object?>;
        expect(prebuilt['voiceName'], 'Charon');

        final Map<String, Object?> firstPart =
            ((((body['contents']! as List<Object?>).first!
                    as Map<String, Object?>)['parts']!
                as List<Object?>).first! as Map<String, Object?>);
        expect(
          firstPart['text'],
          'Langkah kaki terdengar pelan di lorong gelap itu.',
        );
        final Map<String, Object?> speechMetadata =
            firstPart['speechMetadata']! as Map<String, Object?>;
        final String style = speechMetadata['style']! as String;
        expect(style, contains('suspenseful'));
        expect(style, contains('vivid'));

        // Native audio/wav response with RIFF header is preserved verbatim.
        final Uint8List nativeWav = WavEncoder.ensureWavBytes(rawPcm);
        final Uint8List extractedNative = GeminiTtsService.extractAudioBytes(
          buildAudioResponse(audioBytes: nativeWav, mimeType: 'audio/wav'),
        );
        expect(extractedNative.length, nativeWav.length);
        expect(WavEncoder.hasRiffHeader(extractedNative), isTrue);

        // Second identical call MUST reuse disk cache with ZERO network calls.
        final File secondFile = await service.synthesize(
          text: 'Langkah kaki terdengar pelan di lorong gelap itu.',
          voiceName: 'Charon',
          mood: NarrationMood.tense,
          intensity: 0.85,
        );
        expect(calls, 1);
        expect(secondFile.path, firstFile.path);

        // Clearing audio cache removes the WAV file.
        final int cleared = await service.clearAudioCache();
        expect(cleared, 1);
        expect(await firstFile.exists(), isFalse);
      },
    );

    test('prunes disk cache to maxCacheFiles and supports safe prefetch', () async {
      final Directory tempDir = await makeTempDir();
      final Uint8List rawPcm = Uint8List.fromList(List<int>.filled(64, 7));

      int calls = 0;
      final GeminiTtsService service = GeminiTtsService(
        secureStorage: _FakeSecureStorage('byok-key'),
        maxCacheFiles: 3,
        tempDirectoryProvider: () async => tempDir,
        client: MockClient((_) async {
          calls++;
          return http.Response(buildAudioResponse(audioBytes: rawPcm), 200);
        }),
      );

      for (int i = 0; i < 5; i++) {
        await service.synthesize(
          text: 'Paragraph number $i for LRU pruning.',
          voiceName: 'Aoede',
          mood: NarrationMood.calm,
        );
        // Tiny delay so file mtimes separate deterministically.
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }

      expect(calls, 5);
      final Directory cacheDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}${GeminiTtsService.cacheSubdirectoryName}',
      );
      final List<FileSystemEntity> files = await cacheDir.list().toList();
      expect(files.length, lessThanOrEqualTo(3));

      // Prefetch caches upcoming segment cleanly.
      await service.prefetch(
        text: 'Prefetched next paragraph.',
        voiceName: 'Aoede',
        mood: NarrationMood.dialogue,
      );
      expect(calls, 6);
      // Subsequent synthesize of prefetched text hits disk cache.
      await service.synthesize(
        text: 'Prefetched next paragraph.',
        voiceName: 'Aoede',
        mood: NarrationMood.dialogue,
      );
      expect(calls, 6);
    });

    test(
      'throws AiAnalysisException without leaking API key on missing key, 429, 500, timeout, offline, or missing audio',
      () async {
        final Directory tempDir = await makeTempDir();
        const String secretKey = 'DO-NOT-LEAK-THIS-KEY';

        // 1. Missing key -> zero network calls.
        int calls = 0;
        final GeminiTtsService missingKeyService = GeminiTtsService(
          secureStorage: _FakeSecureStorage(null),
          tempDirectoryProvider: () async => tempDir,
          client: MockClient((_) async {
            calls++;
            return http.Response('{}', 200);
          }),
        );
        await expectLater(
          missingKeyService.synthesize(text: 'Hello'),
          throwsA(isA<AiAnalysisException>()),
        );
        expect(calls, 0);

        // 2. HTTP 429 quota exceeded.
        expect(
          GeminiTtsService.defaultRequestTimeout,
          const Duration(seconds: 45),
        );
        final GeminiTtsService quotaService = GeminiTtsService(
          secureStorage: _FakeSecureStorage(secretKey),
          tempDirectoryProvider: () async => tempDir,
          client: MockClient((_) async => http.Response('rate limit', 429)),
        );
        await expectLater(
          quotaService.synthesize(text: 'Quota test'),
          throwsA(
            isA<AiAnalysisException>()
                .having((e) => e.isQuotaOrRateLimit, 'isQuotaOrRateLimit', isTrue)
                .having((e) => e.httpStatusCode, 'httpStatusCode', 429)
                .having((e) => e.message, 'message', isNot(contains(secretKey))),
          ),
        );

        // 3. HTTP 500 server error.
        final GeminiTtsService serverErrService = GeminiTtsService(
          secureStorage: _FakeSecureStorage(secretKey),
          tempDirectoryProvider: () async => tempDir,
          client: MockClient((_) async => http.Response('oops', 500)),
        );
        await expectLater(
          serverErrService.synthesize(text: 'Server 500 test'),
          throwsA(
            isA<AiAnalysisException>()
                .having((e) => e.httpStatusCode, 'httpStatusCode', 500)
                .having(
                  (e) => e.message,
                  'message',
                  isNot(contains(secretKey)),
                ),
          ),
        );

        // 4. Timeout.
        final GeminiTtsService timeoutService = GeminiTtsService(
          secureStorage: _FakeSecureStorage(secretKey),
          requestTimeout: const Duration(milliseconds: 40),
          tempDirectoryProvider: () async => tempDir,
          client: MockClient((_) async {
            await Future<void>.delayed(const Duration(milliseconds: 200));
            return http.Response('{}', 200);
          }),
        );
        await expectLater(
          timeoutService.synthesize(text: 'Timeout test'),
          throwsA(
            isA<AiAnalysisException>()
                .having((e) => e.isTimeout, 'isTimeout', isTrue)
                .having((e) => e.isNetworkError, 'isNetworkError', isFalse),
          ),
        );

        // 5. Offline SocketException.
        final GeminiTtsService offlineService = GeminiTtsService(
          secureStorage: _FakeSecureStorage(secretKey),
          tempDirectoryProvider: () async => tempDir,
          client: MockClient((_) async => throw const SocketException('offline')),
        );
        await expectLater(
          offlineService.synthesize(text: 'Offline test'),
          throwsA(
            isA<AiAnalysisException>().having(
              (e) => e.isNetworkError,
              'isNetworkError',
              isTrue,
            ),
          ),
        );

        // 6. Missing inlineData audio payload.
        final GeminiTtsService noAudioService = GeminiTtsService(
          secureStorage: _FakeSecureStorage(secretKey),
          tempDirectoryProvider: () async => tempDir,
          client: MockClient(
            (_) async => http.Response(
              jsonEncode(<String, Object?>{
                'candidates': <Object?>[
                  <String, Object?>{
                    'content': <String, Object?>{
                      'parts': <Object?>[
                        <String, Object?>{'text': 'Only text, no audio'},
                      ],
                    },
                  },
                ],
              }),
              200,
            ),
          ),
        );
        await expectLater(
          noAudioService.synthesize(text: 'Missing audio test'),
          throwsA(isA<AiAnalysisException>()),
        );
      },
    );

    test(
      'persists per-book WAV audio in FileVaultService, supports zero-network findCachedAudio, and enforces 429 cooldown circuit breaker',
      () async {
        final Directory vaultRoot = await makeTempDir();
        final FileVaultService vault = FileVaultService(
          supportDirectoryProvider: () async => vaultRoot,
        );
        final Uint8List rawPcm = Uint8List.fromList(List<int>.filled(96, 5));

        DateTime fakeNow = DateTime.utc(2026, 12, 24, 9, 0, 0);
        int httpCalls = 0;
        bool return429 = false;

        final GeminiTtsService service = GeminiTtsService(
          secureStorage: _FakeSecureStorage('byok-key'),
          fileVaultService: vault,
          clock: () => fakeNow,
          rateLimitCooldown: const Duration(seconds: 60),
          client: MockClient((_) async {
            httpCalls++;
            if (return429) {
              return http.Response('{"error":"rate_limit"}', 429);
            }
            return http.Response(buildAudioResponse(audioBytes: rawPcm), 200);
          }),
        );

        // 1. First synthesis stores WAV permanently under gemini_audio/book-persist/
        final File stored = await service.synthesize(
          bookId: 'book-persist',
          text: 'Paragraf tersimpan permanen.',
          voiceName: 'Aoede',
          mood: NarrationMood.calm,
        );
        expect(httpCalls, 1);
        expect(stored.path, contains('gemini_audio'));
        expect(stored.path, contains('book-persist'));
        expect(await vault.getTotalGeminiAudioBytes(), greaterThan(44));

        // 2. findCachedAudio finds the clip with ZERO network calls.
        final File? found = await service.findCachedAudio(
          bookId: 'book-persist',
          text: 'Paragraf tersimpan permanen.',
          voiceName: 'Aoede',
          mood: NarrationMood.calm,
        );
        expect(found?.path, stored.path);
        expect(httpCalls, 1);

        // 3. HTTP 429 triggers 60s cooldown; uncached requests skip HTTP immediately.
        return429 = true;
        await expectLater(
          service.synthesize(
            bookId: 'book-persist',
            text: 'Paragraf baru kena 429.',
            voiceName: 'Aoede',
            mood: NarrationMood.tense,
          ),
          throwsA(
            isA<AiAnalysisException>().having(
              (e) => e.isQuotaOrRateLimit,
              'isQuotaOrRateLimit',
              isTrue,
            ),
          ),
        );
        expect(httpCalls, 2);
        expect(service.isInCooldown, isTrue);

        // Uncached synthesize + prefetch during cooldown make ZERO HTTP calls.
        await expectLater(
          service.synthesize(
            bookId: 'book-persist',
            text: 'Paragraf lain saat cooldown.',
            voiceName: 'Aoede',
            mood: NarrationMood.calm,
          ),
          throwsA(isA<AiAnalysisException>()),
        );
        await service.prefetch(
          bookId: 'book-persist',
          text: 'Prefetch saat cooldown.',
          voiceName: 'Aoede',
          mood: NarrationMood.calm,
        );
        expect(httpCalls, 2);

        // Previously cached clip STILL resolves during cooldown with ZERO HTTP calls.
        final File cachedDuringCooldown = await service.synthesize(
          bookId: 'book-persist',
          text: 'Paragraf tersimpan permanen.',
          voiceName: 'Aoede',
          mood: NarrationMood.calm,
        );
        expect(cachedDuringCooldown.path, stored.path);
        expect(httpCalls, 2);

        // 4. Advance clock past 60s -> cooldown clears and HTTP works again.
        fakeNow = fakeNow.add(const Duration(seconds: 61));
        expect(service.isInCooldown, isFalse);
        return429 = false;
        await service.synthesize(
          bookId: 'book-persist',
          text: 'Paragraf setelah cooldown berakhir.',
          voiceName: 'Aoede',
          mood: NarrationMood.calm,
        );
        expect(httpCalls, 3);
      },
    );
  });
}
