import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/core/services/secure_storage_service.dart';
import 'package:narra/features/narration/data/gemini_story_analyzer.dart';
import 'package:narra/features/narration/domain/narration_metadata.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/reader/domain/text_segment.dart';

class _FakeSecureStorageService extends SecureStorageService {
  _FakeSecureStorageService([this._apiKey]) : super.inMemory();

  String? _apiKey;
  bool throwOnRead = false;

  @override
  Future<String?> getGeminiApiKey() async {
    if (throwOnRead) {
      throw const StorageException('Simulated secure storage failure.');
    }
    final String? trimmed = _apiKey?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  @override
  Future<void> setGeminiApiKey(String apiKey) async {
    final String trimmed = apiKey.trim();
    _apiKey = trimmed.isEmpty ? null : trimmed;
  }

  @override
  Future<void> deleteGeminiApiKey() async {
    _apiKey = null;
  }

  @override
  Future<bool> hasGeminiApiKey() async {
    final String? key = await getGeminiApiKey();
    return key != null && key.isNotEmpty;
  }
}

void main() {
  final DateTime fixedTime = DateTime.utc(2026, 12, 23, 18, 45, 0);

  TextSegment makeSegment(int index, String content) {
    return TextSegment(
      id: 'seg-$index',
      bookId: 'book-gemini-1',
      sequenceNo: index,
      pageNumber: (index ~/ 4) + 1,
      paragraphIndex: index,
      content: content,
      charCount: content.length,
      createdAt: fixedTime,
    );
  }

  String wrapGeminiJson(Object payload) {
    return jsonEncode(<String, Object?>{
      'candidates': <Object?>[
        <String, Object?>{
          'content': <String, Object?>{
            'role': 'model',
            'parts': <Object?>[
              <String, Object?>{'text': jsonEncode(payload)},
            ],
          },
        },
      ],
    });
  }

  group('GeminiStoryAnalyzer', () {
    test(
      'sends batched structured JSON requests with limited context and parses valid response',
      () async {
        final List<TextSegment> bookSegments = <TextSegment>[
          for (int i = 0; i < 20; i++)
            makeSegment(i, 'Paragraph $i story text with atmospheric details.'),
        ];

        final List<http.Request> capturedRequests = <http.Request>[];
        final MockClient mockClient = MockClient((http.Request request) async {
          capturedRequests.add(request);
          final Map<String, Object?> decodedBody =
              jsonDecode(request.body) as Map<String, Object?>;
          final List<Object?> contents =
              decodedBody['contents']! as List<Object?>;
          final Map<String, Object?> firstContent =
              contents.first! as Map<String, Object?>;
          final List<Object?> parts = firstContent['parts']! as List<Object?>;
          final String promptText =
              (parts.first! as Map<String, Object?>)['text']! as String;
          final Map<String, Object?> payload =
              jsonDecode(promptText) as Map<String, Object?>;
          final List<Object?> batchItems =
              payload['segments']! as List<Object?>;

          final List<Map<String, Object?>> responseItems = <Map<String, Object?>>[
            for (final Object? entry in batchItems)
              <String, Object?>{
                'segment_id': (entry! as Map<String, Object?>)['segment_id'],
                'mood': 'tense',
                'intensity': 0.78,
                'rate': 0.90,
                'pause_after_ms': 600,
                'confidence': 0.84,
              },
          ];

          return http.Response(
            wrapGeminiJson(<String, Object?>{'segments': responseItems}),
            200,
            headers: const <String, String>{'content-type': 'application/json'},
          );
        });

        final _FakeSecureStorageService storage = _FakeSecureStorageService(
          'test-byok-key-123',
        );
        final GeminiStoryAnalyzer analyzer = GeminiStoryAnalyzer(
          secureStorage: storage,
          client: mockClient,
          batchSize: 6,
          contextSegments: 2,
          clock: () => fixedTime,
        );

        // Request 10 segments starting at index 4 -> should split into 2 batches
        // (6 + 4), never sending the whole 20-segment book in one request.
        final List<NarrationMetadata> results = await analyzer.analyzeWindow(
          segments: bookSegments,
          startIndex: 4,
          count: 10,
        );

        expect(capturedRequests.length, 2);
        expect(results.length, 10);

        for (final http.Request req in capturedRequests) {
          expect(req.method, 'POST');
          expect(req.url.host, GeminiStoryAnalyzer.apiHost);
          expect(GeminiStoryAnalyzer.defaultModel, 'gemini-3.5-flash-lite');
          expect(analyzer.requestTimeout, const Duration(seconds: 20));
          expect(
            req.url.path,
            '/v1beta/models/${GeminiStoryAnalyzer.defaultModel}:generateContent',
          );
          // API key is placed in header only, never in URL query string.
          expect(req.url.queryParameters, isEmpty);
          expect(req.headers['x-goog-api-key'], 'test-byok-key-123');

          final Map<String, Object?> body =
              jsonDecode(req.body) as Map<String, Object?>;
          final Map<String, Object?> genConfig =
              body['generationConfig']! as Map<String, Object?>;
          expect(genConfig['responseMimeType'], 'application/json');
          expect(genConfig['responseSchema'], isA<Map<String, Object?>>());
          expect(genConfig.containsKey('temperature'), isFalse);
          expect(genConfig['thinkingConfig'], <String, Object?>{
            'thinkingLevel': 'MINIMAL',
          });

          final String userJson =
              (((body['contents']! as List<Object?>).first!
                          as Map<String, Object?>)['parts']!
                      as List<Object?>)
                  .first!
                  .let((Object e) => (e as Map<String, Object?>)['text']! as String);
          final Map<String, Object?> payload =
              jsonDecode(userJson) as Map<String, Object?>;
          final List<Object?> segList = payload['segments']! as List<Object?>;
          final List<Object?> before =
              payload['context_before']! as List<Object?>;
          final List<Object?> after =
              payload['context_after']! as List<Object?>;

          expect(segList.length, lessThanOrEqualTo(6));
          expect(before.length, lessThanOrEqualTo(2));
          expect(after.length, lessThanOrEqualTo(2));
        }

        for (int i = 0; i < results.length; i++) {
          final NarrationMetadata item = results[i];
          expect(item.segmentId, 'seg-${4 + i}');
          expect(item.mood, NarrationMood.tense);
          expect(item.intensity, closeTo(0.78, 1e-6));
          expect(item.rateMultiplier, closeTo(0.90, 1e-6));
          expect(item.pauseAfterMs, 600);
          expect(item.confidence, closeTo(0.84, 1e-6));
          expect(item.source, NarrationSource.ai);
          expect(
            item.analysisVersion,
            GeminiStoryAnalyzer.geminiAnalysisVersion,
          );
          expect(item.updatedAt, fixedTime);
        }
      },
    );

    test(
      'clamps out-of-range numeric fields and rejects invalid moods or unknown segment ids',
      () async {
        final List<TextSegment> segments = <TextSegment>[
          makeSegment(0, 'First paragraph.'),
          makeSegment(1, 'Second paragraph.'),
          makeSegment(2, 'Third paragraph.'),
          makeSegment(3, 'Fourth paragraph.'),
          makeSegment(4, 'Fifth paragraph.'),
        ];

        final MockClient mockClient = MockClient((http.Request request) async {
          return http.Response(
            wrapGeminiJson(<String, Object?>{
              'segments': <Object?>[
                // Valid mood with extreme values -> must be clamped.
                <String, Object?>{
                  'segment_id': 'seg-0',
                  'mood': 'action',
                  'intensity': 4.2,
                  'rate': 2.9,
                  'pause_after_ms': 9999,
                  'confidence': 1.7,
                },
                // Valid mood with negative values -> clamped to lower bounds.
                <String, Object?>{
                  'segment_id': 'seg-1',
                  'mood': 'calm',
                  'intensity': -0.8,
                  'rate': 0.1,
                  'pause_after_ms': -500,
                  'confidence': -0.2,
                },
                // Invalid mood -> rejected.
                <String, Object?>{
                  'segment_id': 'seg-2',
                  'mood': 'furious_invalid',
                  'intensity': 0.5,
                  'rate': 1.0,
                  'pause_after_ms': 300,
                  'confidence': 0.7,
                },
                // "unknown" mood not in allowed AI mood enum -> rejected.
                <String, Object?>{
                  'segment_id': 'seg-3',
                  'mood': 'unknown',
                  'intensity': 0.5,
                  'rate': 1.0,
                  'pause_after_ms': 300,
                  'confidence': 0.7,
                },
                // Non-numeric rate -> rejected.
                <String, Object?>{
                  'segment_id': 'seg-4',
                  'mood': 'dialogue',
                  'intensity': 0.5,
                  'rate': 'fast',
                  'pause_after_ms': 300,
                  'confidence': 0.7,
                },
                // Hallucinated segment_id -> rejected.
                <String, Object?>{
                  'segment_id': 'seg-999',
                  'mood': 'romantic',
                  'intensity': 0.5,
                  'rate': 0.95,
                  'pause_after_ms': 400,
                  'confidence': 0.7,
                },
              ],
            }),
            200,
          );
        });

        final GeminiStoryAnalyzer analyzer = GeminiStoryAnalyzer(
          secureStorage: _FakeSecureStorageService('valid-key'),
          client: mockClient,
          clock: () => fixedTime,
        );

        final List<NarrationMetadata> results = await analyzer.analyzeWindow(
          segments: segments,
          startIndex: 0,
          count: 5,
        );

        expect(results.length, 2);

        expect(results[0].segmentId, 'seg-0');
        expect(results[0].mood, NarrationMood.action);
        expect(results[0].intensity, AppLimits.maxUnitScore);
        expect(results[0].rateMultiplier, AppLimits.maxRateMultiplier);
        expect(results[0].pauseAfterMs, AppLimits.maxPauseMs);
        expect(results[0].confidence, AppLimits.maxUnitScore);

        expect(results[1].segmentId, 'seg-1');
        expect(results[1].mood, NarrationMood.calm);
        expect(results[1].intensity, AppLimits.minUnitScore);
        expect(results[1].rateMultiplier, AppLimits.minRateMultiplier);
        expect(results[1].pauseAfterMs, AppLimits.minPauseMs);
        expect(results[1].confidence, AppLimits.minUnitScore);
      },
    );

    test(
      'throws AiAnalysisException without calling network when API key is missing',
      () async {
        int calls = 0;
        final MockClient mockClient = MockClient((http.Request request) async {
          calls++;
          return http.Response('{}', 200);
        });

        final GeminiStoryAnalyzer analyzer = GeminiStoryAnalyzer(
          secureStorage: _FakeSecureStorageService(null),
          client: mockClient,
        );

        await expectLater(
          analyzer.analyzeWindow(
            segments: <TextSegment>[makeSegment(0, 'Hello world.')],
            startIndex: 0,
            count: 1,
          ),
          throwsA(isA<AiAnalysisException>()),
        );
        expect(calls, 0);
      },
    );

    test(
      'throws AiAnalysisException with quota flag on HTTP 429 and on HTTP 500',
      () async {
        final GeminiStoryAnalyzer quotaAnalyzer = GeminiStoryAnalyzer(
          secureStorage: _FakeSecureStorageService('key-429'),
          client: MockClient(
            (_) async => http.Response('{"error":{"code":429}}', 429),
          ),
        );

        await expectLater(
          quotaAnalyzer.analyzeWindow(
            segments: <TextSegment>[makeSegment(0, 'Some prose.')],
            startIndex: 0,
            count: 1,
          ),
          throwsA(
            isA<AiAnalysisException>().having(
              (AiAnalysisException e) => e.isQuotaOrRateLimit,
              'isQuotaOrRateLimit',
              isTrue,
            ),
          ),
        );

        final GeminiStoryAnalyzer serverErrorAnalyzer = GeminiStoryAnalyzer(
          secureStorage: _FakeSecureStorageService('key-500'),
          client: MockClient(
            (_) async => http.Response('Internal Server Error', 500),
          ),
        );

        await expectLater(
          serverErrorAnalyzer.analyzeWindow(
            segments: <TextSegment>[makeSegment(0, 'Some prose.')],
            startIndex: 0,
            count: 1,
          ),
          throwsA(isA<AiAnalysisException>()),
        );
      },
    );

    test(
      'throws AiAnalysisException with network flag on timeout and offline SocketException',
      () async {
        final GeminiStoryAnalyzer timeoutAnalyzer = GeminiStoryAnalyzer(
          secureStorage: _FakeSecureStorageService('key-timeout'),
          requestTimeout: const Duration(milliseconds: 50),
          client: MockClient((_) async {
            await Future<void>.delayed(const Duration(milliseconds: 250));
            return http.Response('{}', 200);
          }),
        );

        await expectLater(
          timeoutAnalyzer.analyzeWindow(
            segments: <TextSegment>[makeSegment(0, 'Slow network test.')],
            startIndex: 0,
            count: 1,
          ),
          throwsA(
            isA<AiAnalysisException>()
                .having((AiAnalysisException e) => e.isTimeout, 'isTimeout', isTrue)
                .having(
                  (AiAnalysisException e) => e.isNetworkError,
                  'isNetworkError',
                  isFalse,
                ),
          ),
        );

        final GeminiStoryAnalyzer offlineAnalyzer = GeminiStoryAnalyzer(
          secureStorage: _FakeSecureStorageService('key-offline'),
          client: MockClient((_) async {
            throw const SocketException('No internet');
          }),
        );

        await expectLater(
          offlineAnalyzer.analyzeWindow(
            segments: <TextSegment>[makeSegment(0, 'Offline test.')],
            startIndex: 0,
            count: 1,
          ),
          throwsA(
            isA<AiAnalysisException>().having(
              (AiAnalysisException e) => e.isNetworkError,
              'isNetworkError',
              isTrue,
            ),
          ),
        );
      },
    );

    test(
      'throws AiAnalysisException on malformed JSON or blocked promptFeedback',
      () async {
        final GeminiStoryAnalyzer malformedAnalyzer = GeminiStoryAnalyzer(
          secureStorage: _FakeSecureStorageService('key-bad-json'),
          client: MockClient((_) async => http.Response('not json {{{', 200)),
        );

        await expectLater(
          malformedAnalyzer.analyzeWindow(
            segments: <TextSegment>[makeSegment(0, 'Broken JSON test.')],
            startIndex: 0,
            count: 1,
          ),
          throwsA(isA<AiAnalysisException>()),
        );

        final GeminiStoryAnalyzer blockedAnalyzer = GeminiStoryAnalyzer(
          secureStorage: _FakeSecureStorageService('key-blocked'),
          client: MockClient(
            (_) async => http.Response(
              jsonEncode(<String, Object?>{
                'promptFeedback': <String, Object?>{'blockReason': 'SAFETY'},
              }),
              200,
            ),
          ),
        );

        await expectLater(
          blockedAnalyzer.analyzeWindow(
            segments: <TextSegment>[makeSegment(0, 'Blocked test.')],
            startIndex: 0,
            count: 1,
          ),
          throwsA(isA<AiAnalysisException>()),
        );
      },
    );

    test(
      'skips thought parts in Gemini 3.5 responses and surfaces sanitized Google error messages without leaking API key',
      () async {
        final List<TextSegment> segments = <TextSegment>[
          makeSegment(0, 'A quiet lantern flickered in the rain.'),
        ];
        final GeminiStoryAnalyzer thoughtAnalyzer = GeminiStoryAnalyzer(
          secureStorage: _FakeSecureStorageService('secret-key-xyz'),
          clock: () => fixedTime,
          client: MockClient(
            (_) async => http.Response(
              jsonEncode(<String, Object?>{
                'candidates': <Object?>[
                  <String, Object?>{
                    'content': <String, Object?>{
                      'parts': <Object?>[
                        <String, Object?>{
                          'thought': true,
                          'text': 'Internal reasoning chain not JSON',
                        },
                        <String, Object?>{
                          'text': jsonEncode(<String, Object?>{
                            'segments': <Object?>[
                              <String, Object?>{
                                'segment_id': 'seg-0',
                                'mood': 'calm',
                                'intensity': 0.4,
                                'rate': 0.98,
                                'pause_after_ms': 400,
                                'confidence': 0.88,
                              },
                            ],
                          }),
                        },
                      ],
                    },
                  },
                ],
              }),
              200,
            ),
          ),
        );

        final List<NarrationMetadata> parsed = await thoughtAnalyzer
            .analyzeWindow(segments: segments, startIndex: 0, count: 1);
        expect(parsed.length, 1);
        expect(parsed.first.mood, NarrationMood.calm);

        const String secretKey = 'AIzaSySecretDoNotLeak12345';
        final GeminiStoryAnalyzer errorAnalyzer = GeminiStoryAnalyzer(
          secureStorage: _FakeSecureStorageService(secretKey),
          client: MockClient(
            (_) async => http.Response(
              jsonEncode(<String, Object?>{
                'error': <String, Object?>{
                  'code': 400,
                  'message': 'API key not valid for $secretKey.',
                },
              }),
              400,
            ),
          ),
        );

        await expectLater(
          errorAnalyzer.analyzeWindow(
            segments: segments,
            startIndex: 0,
            count: 1,
          ),
          throwsA(
            isA<AiAnalysisException>()
                .having((e) => e.httpStatusCode, 'httpStatusCode', 400)
                .having((e) => e.message, 'message', contains('API key not valid'))
                .having((e) => e.message, 'message', isNot(contains(secretKey))),
          ),
        );
      },
    );
  });
}

extension _Let<T> on T {
  R let<R>(R Function(T value) fn) => fn(this);
}
