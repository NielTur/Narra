import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/services/secure_storage_service.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/narration_metadata_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/data/fallback_story_analyzer.dart';
import 'package:narra/features/narration/data/gemini_story_analyzer.dart';
import 'package:narra/features/narration/data/rule_based_story_analyzer.dart';
import 'package:narra/features/narration/domain/narration_metadata.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _InMemorySecureStorage extends SecureStorageService {
  _InMemorySecureStorage([this._apiKey]) : super.inMemory();

  String? _apiKey;

  @override
  Future<String?> getGeminiApiKey() async {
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
  sqfliteFfiInit();

  final DateTime fixedTime = DateTime.utc(2026, 12, 23, 18, 50, 0);

  Book makeBook({String id = 'book-fb', int segmentCount = 6}) {
    return Book(
      id: id,
      title: 'Fallback Chronicle',
      author: 'N. Tester',
      sourceUri: 'content://test/$id.pdf',
      localPath: '/vault/$id.pdf',
      fileName: '$id.pdf',
      fileSize: 2048,
      pageCount: 2,
      segmentCount: segmentCount,
      importStatus: BookImportStatus.ready,
      createdAt: fixedTime,
      updatedAt: fixedTime,
    );
  }

  TextSegment makeSegment(int index, String content, {String bookId = 'book-fb'}) {
    return TextSegment(
      id: 'fb-seg-$index',
      bookId: bookId,
      sequenceNo: index,
      pageNumber: (index ~/ 4) + 1,
      paragraphIndex: index,
      content: content,
      charCount: content.length,
      createdAt: fixedTime,
    );
  }

  String wrapGeminiSegments(List<Map<String, Object?>> items) {
    return jsonEncode(<String, Object?>{
      'candidates': <Object?>[
        <String, Object?>{
          'content': <String, Object?>{
            'role': 'model',
            'parts': <Object?>[
              <String, Object?>{
                'text': jsonEncode(<String, Object?>{'segments': items}),
              },
            ],
          },
        },
      ],
    });
  }

  Future<({AppDatabase db, NarrationMetadataDao metaDao, List<TextSegment> segments})>
  seedBook(List<String> contents) async {
    final AppDatabase db = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      inMemory: true,
    );
    await db.database;
    addTearDown(db.close);

    final List<TextSegment> segments = <TextSegment>[
      for (int i = 0; i < contents.length; i++) makeSegment(i, contents[i]),
    ];
    await BookDao(db).insertBook(makeBook(segmentCount: segments.length));
    await SegmentDao(db).insertSegmentsBatch(segments);
    return (
      db: db,
      metaDao: NarrationMetadataDao(db),
      segments: segments,
    );
  }

  group('FallbackStoryAnalyzer gating (no network when ineligible)', () {
    test(
      'makes zero network calls when AI is disabled, unconsented, or missing API key',
      () async {
        final seeded = await seedBook(<String>[
          'The peaceful morning sunlight drifted over the quiet garden.',
          'He sprinted across the bridge and struck back in battle!',
        ]);

        int networkCalls = 0;
        final MockClient client = MockClient((_) async {
          networkCalls++;
          return http.Response('{}', 200);
        });

        final RuleBasedStoryAnalyzer ruleBased = RuleBasedStoryAnalyzer(
          metadataDao: seeded.metaDao,
          clock: () => fixedTime,
        );

        // Case 1: AI disabled (even with consent and API key)
        final FallbackStoryAnalyzer disabled = FallbackStoryAnalyzer(
          ruleBasedAnalyzer: ruleBased,
          geminiAnalyzer: GeminiStoryAnalyzer(
            secureStorage: _InMemorySecureStorage('secret-key'),
            client: client,
            clock: () => fixedTime,
          ),
          metadataDao: seeded.metaDao,
          loadSettings: () async => UserSettings.defaults(updatedAt: fixedTime).copyWith(
            aiAnalysisEnabled: false,
            aiConsentAccepted: true,
          ),
        );
        final List<NarrationMetadata> resDisabled = await disabled.analyzeWindow(
          segments: seeded.segments,
          startIndex: 0,
          count: 2,
        );
        expect(networkCalls, 0);
        expect(resDisabled.length, 2);
        expect(
          resDisabled.every((m) => m.source == NarrationSource.ruleBased),
          isTrue,
        );

        // Case 2: AI enabled without consent
        final FallbackStoryAnalyzer noConsent = FallbackStoryAnalyzer(
          ruleBasedAnalyzer: ruleBased,
          geminiAnalyzer: GeminiStoryAnalyzer(
            secureStorage: _InMemorySecureStorage('secret-key'),
            client: client,
            clock: () => fixedTime,
          ),
          metadataDao: seeded.metaDao,
          loadSettings: () async => UserSettings.defaults(updatedAt: fixedTime).copyWith(
            aiAnalysisEnabled: true,
            aiConsentAccepted: false,
          ),
        );
        final List<NarrationMetadata> resNoConsent = await noConsent.analyzeWindow(
          segments: seeded.segments,
          startIndex: 0,
          count: 2,
        );
        expect(networkCalls, 0);
        expect(
          resNoConsent.every((m) => m.source == NarrationSource.ruleBased),
          isTrue,
        );

        // Case 3: AI enabled + consented, but no API key
        final FallbackStoryAnalyzer noKey = FallbackStoryAnalyzer(
          ruleBasedAnalyzer: ruleBased,
          geminiAnalyzer: GeminiStoryAnalyzer(
            secureStorage: _InMemorySecureStorage(null),
            client: client,
            clock: () => fixedTime,
          ),
          metadataDao: seeded.metaDao,
          loadSettings: () async => UserSettings.defaults(updatedAt: fixedTime).copyWith(
            aiAnalysisEnabled: true,
            aiConsentAccepted: true,
          ),
        );
        final List<NarrationMetadata> resNoKey = await noKey.analyzeWindow(
          segments: seeded.segments,
          startIndex: 0,
          count: 2,
        );
        expect(networkCalls, 0);
        expect(
          resNoKey.every((m) => m.source == NarrationSource.ruleBased),
          isTrue,
        );
      },
    );
  });

  group('FallbackStoryAnalyzer AI caching, smoothing & manual protection', () {
    test(
      'saves AI rows, applies adjacent rate smoothing, reuses cache, and protects manual rows',
      () async {
        final seeded = await seedBook(<String>[
          'Manual paragraph with user override.',
          'Quiet slow scene in the library.',
          'Sudden chase through the streets!',
          'Another intense leap across rooftops!',
        ]);

        // Pre-seed a manual override on segment 0 that MUST NEVER be overwritten.
        final NarrationMetadata manualRow = NarrationMetadata(
          id: 'manual-keep',
          segmentId: seeded.segments[0].id,
          mood: NarrationMood.calm,
          intensity: 0.25,
          rateMultiplier: 0.90,
          pitchAdjustment: 0.0,
          pauseAfterMs: 400,
          source: NarrationSource.manual,
          confidence: 1.0,
          analysisVersion: 'manual-v1',
          updatedAt: fixedTime,
        );
        await seeded.metaDao.upsertMetadata(manualRow);

        int networkCalls = 0;
        final List<String> sentSegmentIds = <String>[];
        final MockClient mockClient = MockClient((http.Request request) async {
          networkCalls++;
          final Map<String, Object?> body =
              jsonDecode(request.body) as Map<String, Object?>;
          final String userText =
              (((body['contents']! as List<Object?>).first!
                          as Map<String, Object?>)['parts']!
                      as List<Object?>)
                  .first!
                  .toString();
          expect(userText, isNot(contains('"segment_id":"fb-seg-0"')));

          final Map<String, Object?> payload =
              jsonDecode(
                ((((body['contents']! as List<Object?>).first!
                                as Map<String, Object?>)['parts']!
                            as List<Object?>)
                        .first!
                    as Map<String, Object?>)['text']! as String,
              ) as Map<String, Object?>;
          for (final Object? s in payload['segments']! as List<Object?>) {
            sentSegmentIds.add(
              (s! as Map<String, Object?>)['segment_id']! as String,
            );
          }

          // Deliberately return abrupt rate jumps to verify smoothing.
          return http.Response(
            wrapGeminiSegments(<Map<String, Object?>>[
              <String, Object?>{
                'segment_id': 'fb-seg-1',
                'mood': 'tense',
                'intensity': 0.80,
                'rate': 0.75, // Jump -0.15 from manual 0.90 -> smoothed to 0.84
                'pause_after_ms': 600,
                'confidence': 0.85,
              },
              <String, Object?>{
                'segment_id': 'fb-seg-2',
                'mood': 'action',
                'intensity': 0.95,
                'rate': 1.25, // Jump +0.41 from 0.84 -> smoothed to 0.90
                'pause_after_ms': 250,
                'confidence': 0.90,
              },
              <String, Object?>{
                'segment_id': 'fb-seg-3',
                'mood': 'action',
                'intensity': 0.95,
                'rate': 1.25, // Jump +0.35 from 0.90 -> smoothed to 0.96
                'pause_after_ms': 250,
                'confidence': 0.90,
              },
            ]),
            200,
          );
        });

        final FallbackStoryAnalyzer analyzer = FallbackStoryAnalyzer(
          ruleBasedAnalyzer: RuleBasedStoryAnalyzer(
            metadataDao: seeded.metaDao,
            clock: () => fixedTime,
          ),
          geminiAnalyzer: GeminiStoryAnalyzer(
            secureStorage: _InMemorySecureStorage('byok-key'),
            client: mockClient,
            clock: () => fixedTime,
          ),
          metadataDao: seeded.metaDao,
          loadSettings: () async => UserSettings.defaults(updatedAt: fixedTime).copyWith(
            aiAnalysisEnabled: true,
            aiConsentAccepted: true,
          ),
        );

        final List<NarrationMetadata> firstPass = await analyzer.analyzeWindow(
          segments: seeded.segments,
          startIndex: 0,
          count: 4,
        );

        expect(networkCalls, 1);
        expect(sentSegmentIds, <String>['fb-seg-1', 'fb-seg-2', 'fb-seg-3']);
        expect(firstPass.length, 4);

        // Manual row preserved intact.
        expect(firstPass[0].source, NarrationSource.manual);
        expect(firstPass[0].rateMultiplier, closeTo(0.90, 1e-6));

        // AI rows persisted with source=ai & analysis_version, smoothly transitioned.
        for (int i = 1; i < 4; i++) {
          expect(firstPass[i].source, NarrationSource.ai);
          expect(
            firstPass[i].analysisVersion,
            GeminiStoryAnalyzer.geminiAnalysisVersion,
          );
          final double delta =
              (firstPass[i].rateMultiplier - firstPass[i - 1].rateMultiplier)
                  .abs();
          expect(
            delta,
            lessThanOrEqualTo(AppLimits.maxAdjacentRateDelta + 1e-9),
            reason: 'Adjacent rate jump at index $i exceeded 0.06',
          );
        }
        expect(firstPass[1].rateMultiplier, closeTo(0.84, 1e-6));
        expect(firstPass[2].rateMultiplier, closeTo(0.90, 1e-6));
        expect(firstPass[3].rateMultiplier, closeTo(0.96, 1e-6));

        // Verify persisted in SQLite.
        final Map<String, NarrationMetadata> stored =
            await seeded.metaDao.getAllForBook('book-fb');
        expect(stored['fb-seg-0']!.source, NarrationSource.manual);
        expect(stored['fb-seg-1']!.source, NarrationSource.ai);
        expect(stored['fb-seg-2']!.source, NarrationSource.ai);
        expect(stored['fb-seg-3']!.source, NarrationSource.ai);

        // Second pass over the same window MUST reuse cache with ZERO network calls.
        final List<NarrationMetadata> secondPass = await analyzer.analyzeWindow(
          segments: seeded.segments,
          startIndex: 0,
          count: 4,
        );
        expect(networkCalls, 1);
        expect(secondPass.length, 4);
        expect(secondPass[1].source, NarrationSource.ai);
        expect(secondPass[1].rateMultiplier, closeTo(0.84, 1e-6));
      },
    );

    test(
      'falls back to rule-based for missing/invalid segments in a partial AI response',
      () async {
        final seeded = await seedBook(<String>[
          'Shadows crept down the silent corridor...',
          'He sprinted across the bridge and struck back in battle!',
        ]);

        final MockClient mockClient = MockClient((_) async {
          return http.Response(
            wrapGeminiSegments(<Map<String, Object?>>[
              <String, Object?>{
                'segment_id': 'fb-seg-0',
                'mood': 'tense',
                'intensity': 0.8,
                'rate': 0.90,
                'pause_after_ms': 600,
                'confidence': 0.85,
              },
              // Invalid mood for seg-1 -> rejected by Gemini validator,
              // so FallbackStoryAnalyzer must fill seg-1 via rule-based.
              <String, Object?>{
                'segment_id': 'fb-seg-1',
                'mood': 'not_a_real_mood',
                'intensity': 0.9,
                'rate': 1.10,
                'pause_after_ms': 250,
                'confidence': 0.9,
              },
            ]),
            200,
          );
        });

        final FallbackStoryAnalyzer analyzer = FallbackStoryAnalyzer(
          ruleBasedAnalyzer: RuleBasedStoryAnalyzer(
            metadataDao: seeded.metaDao,
            clock: () => fixedTime,
          ),
          geminiAnalyzer: GeminiStoryAnalyzer(
            secureStorage: _InMemorySecureStorage('byok-key'),
            client: mockClient,
            clock: () => fixedTime,
          ),
          metadataDao: seeded.metaDao,
          loadSettings: () async => UserSettings.defaults(updatedAt: fixedTime).copyWith(
            aiAnalysisEnabled: true,
            aiConsentAccepted: true,
          ),
        );

        final List<NarrationMetadata> results = await analyzer.analyzeWindow(
          segments: seeded.segments,
          startIndex: 0,
          count: 2,
        );

        expect(results.length, 2);
        expect(results[0].source, NarrationSource.ai);
        expect(results[1].source, NarrationSource.ruleBased);
        expect(
          (results[1].rateMultiplier - results[0].rateMultiplier).abs(),
          lessThanOrEqualTo(AppLimits.maxAdjacentRateDelta + 1e-9),
        );
      },
    );

    test(
      'auto-prefetches next window once without chaining infinitely',
      () async {
        final seeded = await seedBook(<String>[
          for (int i = 0; i < 12; i++) 'Story paragraph $i with gentle rhythm.',
        ]);

        int networkCalls = 0;
        final Completer<void> prefetchDone = Completer<void>();
        final MockClient mockClient = MockClient((http.Request request) async {
          networkCalls++;
          final Map<String, Object?> body =
              jsonDecode(request.body) as Map<String, Object?>;
          final Map<String, Object?> payload =
              jsonDecode(
                ((((body['contents']! as List<Object?>).first!
                                as Map<String, Object?>)['parts']!
                            as List<Object?>)
                        .first!
                    as Map<String, Object?>)['text']! as String,
              ) as Map<String, Object?>;
          final List<Object?> segs = payload['segments']! as List<Object?>;
          final List<Map<String, Object?>> items = <Map<String, Object?>>[
            for (final Object? s in segs)
              <String, Object?>{
                'segment_id': (s! as Map<String, Object?>)['segment_id'],
                'mood': 'calm',
                'intensity': 0.3,
                'rate': 1.0,
                'pause_after_ms': 300,
                'confidence': 0.8,
              },
          ];
          if (networkCalls == 2 && !prefetchDone.isCompleted) {
            prefetchDone.complete();
          }
          return http.Response(wrapGeminiSegments(items), 200);
        });

        final FallbackStoryAnalyzer analyzer = FallbackStoryAnalyzer(
          ruleBasedAnalyzer: RuleBasedStoryAnalyzer(
            metadataDao: seeded.metaDao,
            clock: () => fixedTime,
          ),
          geminiAnalyzer: GeminiStoryAnalyzer(
            secureStorage: _InMemorySecureStorage('byok-key'),
            client: mockClient,
            batchSize: 4,
            clock: () => fixedTime,
          ),
          metadataDao: seeded.metaDao,
          autoPrefetchNextWindow: true,
          prefetchWindowSize: 4,
          loadSettings: () async => UserSettings.defaults(updatedAt: fixedTime).copyWith(
            aiAnalysisEnabled: true,
            aiConsentAccepted: true,
          ),
        );

        // Foreground window 0..3 -> triggers ONE prefetch for 4..7, NOT 8..11.
        await analyzer.analyzeWindow(
          segments: seeded.segments,
          startIndex: 0,
          count: 4,
        );
        await prefetchDone.future.timeout(const Duration(seconds: 2));
        // Give DB write from prefetch a brief turn to settle.
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(networkCalls, 2);
        final Map<String, NarrationMetadata> stored =
            await seeded.metaDao.getAllForBook('book-fb');
        expect(stored.containsKey('fb-seg-4'), isTrue);
        expect(stored.containsKey('fb-seg-7'), isTrue);
        expect(stored.containsKey('fb-seg-8'), isFalse);
      },
    );
  });

  group('FallbackStoryAnalyzer failure resilience', () {
    Future<void> verifyFallbackOnClient(
      String scenario,
      MockClient client, {
      Duration timeout = const Duration(seconds: 10),
    }) async {
      final seeded = await seedBook(<String>[
        'The quiet morning sunlight drifted across the peaceful garden.',
        'He sprinted across the bridge! Arrows crashed around him!',
      ]);

      final FallbackStoryAnalyzer analyzer = FallbackStoryAnalyzer(
        ruleBasedAnalyzer: RuleBasedStoryAnalyzer(
          metadataDao: seeded.metaDao,
          clock: () => fixedTime,
        ),
        geminiAnalyzer: GeminiStoryAnalyzer(
          secureStorage: _InMemorySecureStorage('byok-key'),
          client: client,
          requestTimeout: timeout,
          clock: () => fixedTime,
        ),
        metadataDao: seeded.metaDao,
        loadSettings: () async => UserSettings.defaults(updatedAt: fixedTime).copyWith(
          aiAnalysisEnabled: true,
          aiConsentAccepted: true,
        ),
      );

      final List<NarrationMetadata> results = await analyzer.analyzeWindow(
        segments: seeded.segments,
        startIndex: 0,
        count: 2,
      );

      expect(results.length, 2, reason: 'Failed fallback on $scenario');
      expect(
        results.every((m) => m.source == NarrationSource.ruleBased),
        isTrue,
        reason: 'Expected rule-based fallback on $scenario',
      );
      expect(results[0].mood, NarrationMood.calm);
      expect(results[1].mood, NarrationMood.action);
    }

    test('falls back to rule-based on HTTP 429 quota exceeded', () async {
      await verifyFallbackOnClient(
        'HTTP 429',
        MockClient((_) async => http.Response('{"error":"quota"}', 429)),
      );
    });

    test('falls back to rule-based on HTTP 500 server error', () async {
      await verifyFallbackOnClient(
        'HTTP 500',
        MockClient((_) async => http.Response('Server Error', 500)),
      );
    });

    test('falls back to rule-based on request timeout', () async {
      await verifyFallbackOnClient(
        'timeout',
        MockClient((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return http.Response('{}', 200);
        }),
        timeout: const Duration(milliseconds: 40),
      );
    });

    test('falls back to rule-based on malformed JSON response', () async {
      await verifyFallbackOnClient(
        'malformed JSON',
        MockClient((_) async => http.Response('{{{invalid json', 200)),
      );
    });

    test(
      'emits onAiStatusChanged fallback notice on failure and clears it on AI success',
      () async {
        final seeded = await seedBook(<String>[
          'A quiet evening settled over the valley.',
        ]);

        bool shouldFail = true;
        final List<String?> notices = <String?>[];
        final FallbackStoryAnalyzer analyzer = FallbackStoryAnalyzer(
          ruleBasedAnalyzer: RuleBasedStoryAnalyzer(
            metadataDao: seeded.metaDao,
            clock: () => fixedTime,
          ),
          geminiAnalyzer: GeminiStoryAnalyzer(
            secureStorage: _InMemorySecureStorage('byok-key'),
            client: MockClient((_) async {
              if (shouldFail) {
                return http.Response('{"error":{"code":429}}', 429);
              }
              return http.Response(
                wrapGeminiSegments(<Map<String, Object?>>[
                  <String, Object?>{
                    'segment_id': 'fb-seg-0',
                    'mood': 'calm',
                    'intensity': 0.35,
                    'rate': 0.96,
                    'pause_after_ms': 420,
                    'confidence': 0.9,
                  },
                ]),
                200,
              );
            }),
            clock: () => fixedTime,
          ),
          metadataDao: seeded.metaDao,
          onAiStatusChanged: notices.add,
          loadSettings: () async => UserSettings.defaults(updatedAt: fixedTime)
              .copyWith(aiAnalysisEnabled: true, aiConsentAccepted: true),
        );

        await analyzer.analyzeWindow(
          segments: seeded.segments,
          startIndex: 0,
          count: 1,
        );
        expect(notices.last, isNotNull);
        expect(notices.last, contains('429'));

        // Next call succeeds -> clears notice to null.
        shouldFail = false;
        await analyzer.analyzeWindow(
          segments: seeded.segments,
          startIndex: 0,
          count: 1,
        );
        expect(notices.last, isNull);
      },
    );
  });
}
