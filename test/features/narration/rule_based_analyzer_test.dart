import 'package:flutter_test/flutter_test.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/constants/pacing_defaults.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/narration_metadata_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/data/rule_based_story_analyzer.dart';
import 'package:narra/features/narration/domain/narration_metadata.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/narration/domain/story_context_analyzer.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  final DateTime fixedTime = DateTime.utc(2026, 12, 23, 12, 0, 0);

  TextSegment makeSegment(int index, String content, {String bookId = 'book-1'}) {
    return TextSegment(
      id: 'seg-$index',
      bookId: bookId,
      sequenceNo: index,
      pageNumber: (index ~/ 4) + 1,
      paragraphIndex: index,
      content: content,
      charCount: content.length,
      createdAt: fixedTime,
    );
  }

  Book makeBook({String id = 'book-1'}) {
    return Book(
      id: id,
      title: 'Test Chronicle',
      author: 'N. Author',
      sourceUri: 'content://test/$id.pdf',
      localPath: '/vault/$id.pdf',
      fileName: '$id.pdf',
      fileSize: 4096,
      pageCount: 4,
      segmentCount: 10,
      importStatus: BookImportStatus.ready,
      createdAt: fixedTime,
      updatedAt: fixedTime,
    );
  }

  group('RuleBasedStoryAnalyzer', () {
    late RuleBasedStoryAnalyzer analyzer;

    setUp(() {
      analyzer = RuleBasedStoryAnalyzer(clock: () => fixedTime);
    });

    test('classifies all mood categories across English and Indonesian prose', () async {
      final Map<NarrationMood, String> samples = <NarrationMood, String>{
        NarrationMood.calm:
            'The quiet morning sunlight drifted across the peaceful garden while warm tea rested on the table.',
        NarrationMood.dialogue:
            '"Apakah kamu sudah siap berangkat hari ini?" tanyanya pelan. "Tentu saja, mari kita jalan sekarang," jawabnya.',
        NarrationMood.romantic:
            'She held his hand with gentle warmth and tender affection, whispering words of love as he blushed.',
        NarrationMood.tense:
            'Darkness crept down the silent corridor... Suddenly heavy footsteps echoed in the shadows, filling him with dread.',
        NarrationMood.action:
            'He sprinted across the bridge! Arrows crashed around him! He leapt, dodged the blade, and struck back!',
        NarrationMood.emotional:
            'Air mata jatuh perlahan di pipinya. Kesedihan dan rasa kehilangan atas perpisahan itu terasa begitu pilu.',
        NarrationMood.unknown:
            'Appendix 4.2 lists the catalog numbers 104, 208, and 312 for archival indexing.',
      };

      for (final MapEntry<NarrationMood, String> entry in samples.entries) {
        final List<NarrationMetadata> result = await analyzer.analyzeWindow(
          segments: <TextSegment>[makeSegment(0, entry.value)],
          startIndex: 0,
          count: 1,
        );
        expect(result.length, 1);
        expect(
          result.single.mood,
          entry.key,
          reason: 'Expected ${entry.key} for "${entry.value}"',
        );
        expect(result.single.source, NarrationSource.ruleBased);
        expect(result.single.analysisVersion, PacingDefaults.ruleAnalysisVersion);
      }
    });

    test('uses sliding context window so neutral bridging paragraphs inherit surrounding scene mood', () async {
      const String bridgeText =
          'He reached for the brass handle and pulled the wooden door open.';

      // In isolation, the neutral bridge has no mood cues -> unknown.
      final List<NarrationMetadata> isolated = await analyzer.analyzeWindow(
        segments: <TextSegment>[makeSegment(0, bridgeText)],
        startIndex: 0,
        count: 1,
      );
      expect(isolated.single.mood, NarrationMood.unknown);

      // Inside a tense scene window [i-2..i+2], the neutral bridge stays tense.
      final List<TextSegment> tenseScene = <TextSegment>[
        makeSegment(
          0,
          'Shadows stretched across the silent hall as uneasy footsteps approached from the darkness.',
        ),
        makeSegment(
          1,
          'He trembled in the eerie silence... Was someone hidden behind the door watching him?',
        ),
        makeSegment(2, bridgeText),
        makeSegment(
          3,
          'A cold threat hung in the breathless darkness as his heartbeat pounded with dread.',
        ),
        makeSegment(
          4,
          'Suddenly a suspicious creak echoed in the shadows, warning of a trap.',
        ),
      ];

      final List<NarrationMetadata> contextual = await analyzer.analyzeWindow(
        segments: tenseScene,
        startIndex: 0,
        count: tenseScene.length,
      );

      expect(contextual.length, 5);
      expect(contextual[2].mood, NarrationMood.tense);
    });

    test('smooths adjacent segment rate multipliers so delta never exceeds 0.06', () async {
      final List<TextSegment> dramaticShift = <TextSegment>[
        makeSegment(
          0,
          'He sprinted! The explosion shattered the gate! He dodged, charged, and struck the blade!',
        ),
        makeSegment(
          1,
          'Tears fell as grief and heartbreak overwhelmed her. She wept and sobbed in painful sorrow over the loss and goodbye.',
        ),
        makeSegment(
          2,
          'She cried alone in deep loneliness, mourning the painful memories and sorrowful farewell.',
        ),
        makeSegment(
          3,
          'He leapt forward! The battle erupted! He ran, fought, and crashed through the flames!',
        ),
        makeSegment(
          4,
          'He attacked and sprinted faster as the sword struck and sparks exploded everywhere!',
        ),
      ];

      final List<NarrationMetadata> results = await analyzer.analyzeWindow(
        segments: dramaticShift,
        startIndex: 0,
        count: dramaticShift.length,
      );

      expect(results.length, dramaticShift.length);
      for (int i = 1; i < results.length; i++) {
        final double delta =
            (results[i].rateMultiplier - results[i - 1].rateMultiplier).abs();
        expect(
          delta,
          lessThanOrEqualTo(AppLimits.maxAdjacentRateDelta + 1e-9),
          reason:
              'Jump from seg ${i - 1} (${results[i - 1].rateMultiplier}) '
              'to seg $i (${results[i].rateMultiplier}) exceeded 0.06',
        );
      }
    });

    test('clamps all pacing outputs within AppLimits bounds', () async {
      final List<TextSegment> extreme = <TextSegment>[
        makeSegment(
          0,
          'Run! Sprint! Attack! Fight! Battle! Explosion! Crashed! Shattered! Dodged! Fired! Escaped! Slammed!!!',
        ),
        makeSegment(
          1,
          'Silence... darkness... shadow... dread... tremble... trap... danger... footsteps...?!',
        ),
        makeSegment(2, '   '),
      ];

      final List<NarrationMetadata> results = await analyzer.analyzeWindow(
        segments: extreme,
        startIndex: 0,
        count: extreme.length,
      );

      for (final NarrationMetadata meta in results) {
        expect(
          meta.rateMultiplier,
          inInclusiveRange(
            AppLimits.minRateMultiplier,
            AppLimits.maxRateMultiplier,
          ),
        );
        expect(
          meta.intensity,
          inInclusiveRange(AppLimits.minUnitScore, AppLimits.maxUnitScore),
        );
        expect(
          meta.pauseAfterMs,
          inInclusiveRange(AppLimits.minPauseMs, AppLimits.maxPauseMs),
        );
        if (meta.pitchAdjustment != null) {
          expect(
            meta.pitchAdjustment!,
            inInclusiveRange(
              AppLimits.minPitchAdjustment,
              AppLimits.maxPitchAdjustment,
            ),
          );
        }
        if (meta.confidence != null) {
          expect(
            meta.confidence!,
            inInclusiveRange(AppLimits.minUnitScore, AppLimits.maxUnitScore),
          );
        }
      }
    });

    test('caches results in NarrationMetadataDao and preserves manual and AI overrides', () async {
      final AppDatabase db = AppDatabase(
        databaseFactory: databaseFactoryFfi,
        inMemory: true,
      );
      addTearDown(db.close);

      final BookDao bookDao = BookDao(db);
      final SegmentDao segmentDao = SegmentDao(db);
      final NarrationMetadataDao metaDao = NarrationMetadataDao(db);

      await bookDao.insertBook(makeBook());
      final List<TextSegment> segments = <TextSegment>[
        makeSegment(
          0,
          'He sprinted across the arena and struck the shield during the battle!',
        ),
        makeSegment(
          1,
          'The peaceful morning breeze drifted gently across the quiet garden.',
        ),
        makeSegment(
          2,
          'Shadows crept in the darkness as silent footsteps echoed nearby.',
        ),
      ];
      await segmentDao.insertSegmentsBatch(segments);

      // Seed one manual row and one AI row that MUST NOT be overwritten.
      final NarrationMetadata manualRow = NarrationMetadata(
        id: 'manual-0',
        segmentId: segments[0].id,
        mood: NarrationMood.calm,
        intensity: 0.2,
        rateMultiplier: 0.95,
        pitchAdjustment: 0.0,
        pauseAfterMs: 400,
        source: NarrationSource.manual,
        confidence: 1.0,
        analysisVersion: 'manual-v1',
        updatedAt: fixedTime,
      );
      final NarrationMetadata aiRow = NarrationMetadata(
        id: 'ai-1',
        segmentId: segments[1].id,
        mood: NarrationMood.romantic,
        intensity: 0.62,
        rateMultiplier: 0.92,
        pitchAdjustment: -0.02,
        pauseAfterMs: 500,
        source: NarrationSource.ai,
        confidence: 0.85,
        analysisVersion: 'gemini-v1',
        updatedAt: fixedTime,
      );
      await metaDao.upsertMetadataBatch(<NarrationMetadata>[manualRow, aiRow]);

      final RuleBasedStoryAnalyzer cachedAnalyzer = RuleBasedStoryAnalyzer(
        metadataDao: metaDao,
        clock: () => fixedTime,
      );

      final List<NarrationMetadata> firstRun = await cachedAnalyzer
          .analyzeWindow(segments: segments, startIndex: 0, count: 3);

      expect(firstRun[0].source, NarrationSource.manual);
      expect(firstRun[0].rateMultiplier, 0.95);
      expect(firstRun[1].source, NarrationSource.ai);
      expect(firstRun[1].mood, NarrationMood.romantic);
      expect(firstRun[2].source, NarrationSource.ruleBased);
      expect(firstRun[2].mood, NarrationMood.tense);

      // Verify segment 2 was persisted and reused on the second call.
      final NarrationMetadata? persistedSeg2 = await metaDao.getBySegmentId(
        segments[2].id,
      );
      expect(persistedSeg2, isNotNull);
      expect(persistedSeg2!.id, firstRun[2].id);

      final List<NarrationMetadata> secondRun = await cachedAnalyzer
          .analyzeWindow(segments: segments, startIndex: 0, count: 3);
      expect(secondRun[2].id, firstRun[2].id);
    });

    test('NarrationMetadataFallback returns safe neutral defaults', () {
      final TextSegment seg = makeSegment(0, 'Any text');
      final NarrationMetadata fallback = NarrationMetadataFallback.forSegment(
        seg,
        now: fixedTime,
      );
      expect(fallback.segmentId, seg.id);
      expect(fallback.mood, NarrationMood.unknown);
      expect(fallback.rateMultiplier, 1.0);
      expect(fallback.pauseAfterMs, 300);
      expect(fallback.source, NarrationSource.fallback);
    });

    test('handles out-of-bounds or empty requests safely', () async {
      expect(
        await analyzer.analyzeWindow(
          segments: const <TextSegment>[],
          startIndex: 0,
          count: 5,
        ),
        isEmpty,
      );
      expect(
        await analyzer.analyzeWindow(
          segments: <TextSegment>[makeSegment(0, 'Hello')],
          startIndex: 5,
          count: 2,
        ),
        isEmpty,
      );
      expect(
        await analyzer.analyzeWindow(
          segments: <TextSegment>[makeSegment(0, 'Hello')],
          startIndex: 0,
          count: 0,
        ),
        isEmpty,
      );
    });
  });
}
