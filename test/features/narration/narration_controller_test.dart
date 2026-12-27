import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/progress_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/database/daos/settings_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/domain/narration_metadata.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/narration/domain/playback_state.dart';
import 'package:narra/features/narration/domain/story_context_analyzer.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:narra/features/settings/presentation/settings_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FakeTtsAdapter implements TtsAdapter {
  FakeTtsAdapter({
    this.failOnInit = false,
    this.failOnSpeak = false,
    this.speakDelay = Duration.zero,
    this.stopDelay = Duration.zero,
    this.voices = const <TtsVoiceInfo>[
      TtsVoiceInfo(name: 'id-id-x-dfz-local', locale: 'id-ID'),
      TtsVoiceInfo(name: 'en-us-x-sfg-local', locale: 'en-US'),
    ],
  });

  bool failOnInit;
  bool failOnSpeak;
  Duration speakDelay;
  Duration stopDelay;
  List<TtsVoiceInfo> voices;

  final List<String> spokenTexts = <String>[];
  final List<double> speechRates = <double>[];
  final List<double> pitches = <double>[];
  final List<String?> selectedVoices = <String?>[];
  int stopCount = 0;
  int activeSpeaks = 0;
  int maxConcurrentSpeaks = 0;

  VoidCallback? _onStart;
  VoidCallback? _onComplete;
  VoidCallback? _onCancel;
  TtsErrorCallback? _onError;
  TtsProgressCallback? _onProgress;
  VoidCallback? _onAudioInterruption;

  @override
  Future<void> initialize() async {
    if (failOnInit) {
      throw const TtsException('TTS engine not installed.');
    }
  }

  @override
  Future<List<TtsVoiceInfo>> getAvailableVoices() async => voices;

  @override
  Future<void> setSpeechRate(double logicalRate) async {
    speechRates.add(logicalRate);
  }

  @override
  Future<void> setPitch(double pitch) async {
    pitches.add(pitch);
  }

  @override
  Future<void> setVoice(String? voiceName) async {
    selectedVoices.add(voiceName);
  }

  @override
  Future<void> speak(String text) async {
    if (failOnSpeak) {
      throw const TtsException('TTS speak declined.');
    }
    if (speakDelay > Duration.zero) {
      await Future<void>.delayed(speakDelay);
    }
    activeSpeaks++;
    if (activeSpeaks > maxConcurrentSpeaks) {
      maxConcurrentSpeaks = activeSpeaks;
    }
    spokenTexts.add(text);
    _onStart?.call();
  }

  @override
  Future<void> stop() async {
    if (stopDelay > Duration.zero) {
      await Future<void>.delayed(stopDelay);
    }
    stopCount++;
    activeSpeaks = 0;
    _onCancel?.call();
  }

  @override
  Future<void> dispose() async {
    activeSpeaks = 0;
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

  void emitProgress(int start, int end, String word) {
    _onProgress?.call(start, end, word);
  }

  void emitComplete() {
    activeSpeaks = 0;
    _onComplete?.call();
  }

  void emitError(String message) {
    activeSpeaks = 0;
    _onError?.call(message);
  }

  void emitAudioInterruption() {
    _onAudioInterruption?.call();
  }
}

class _StubAnalyzer implements StoryContextAnalyzer {
  _StubAnalyzer(this.metadataBySegmentId, {this.shouldThrow = false});

  final Map<String, NarrationMetadata> metadataBySegmentId;
  final bool shouldThrow;

  @override
  String get analysisVersion => 'stub-v1';

  @override
  Future<List<NarrationMetadata>> analyzeWindow({
    required List<TextSegment> segments,
    required int startIndex,
    required int count,
  }) async {
    if (shouldThrow) {
      throw StateError('Simulated analyzer outage');
    }
    final List<NarrationMetadata> list = <NarrationMetadata>[];
    final int end = (startIndex + count).clamp(0, segments.length);
    for (int i = startIndex; i < end; i++) {
      final TextSegment seg = segments[i];
      list.add(
        metadataBySegmentId[seg.id] ??
            NarrationMetadataFallback.forSegment(seg),
      );
    }
    return list;
  }
}

void main() {
  sqfliteFfiInit();

  final DateTime baseTime = DateTime.utc(2026, 12, 23, 14, 0, 0);

  Book makeBook({String id = 'book-1'}) => Book(
    id: id,
    title: 'Chronicles of Rhythm',
    author: 'Narra Tester',
    sourceUri: 'content://test/$id.pdf',
    localPath: '/vault/$id.pdf',
    fileName: '$id.pdf',
    fileSize: 8192,
    pageCount: 3,
    segmentCount: 3,
    importStatus: BookImportStatus.ready,
    createdAt: baseTime,
    updatedAt: baseTime,
  );

  List<TextSegment> makeSegments({String bookId = 'book-1'}) => <TextSegment>[
    TextSegment(
      id: 'seg-0',
      bookId: bookId,
      sequenceNo: 0,
      pageNumber: 1,
      paragraphIndex: 0,
      content: 'The quick brown fox jumps over the lazy dog.',
      charCount: 44,
      createdAt: baseTime,
    ),
    TextSegment(
      id: 'seg-1',
      bookId: bookId,
      sequenceNo: 1,
      pageNumber: 2,
      paragraphIndex: 1,
      content: 'He sprinted across the bridge and dodged the falling blade!',
      charCount: 59,
      createdAt: baseTime,
    ),
    TextSegment(
      id: 'seg-2',
      bookId: bookId,
      sequenceNo: 2,
      pageNumber: 3,
      paragraphIndex: 2,
      content: 'Tears fell softly in the silence after the long goodbye.',
      charCount: 56,
      createdAt: baseTime,
    ),
  ];

  NarrationMetadata makeMeta(
    String segmentId, {
    required NarrationMood mood,
    required double rateMultiplier,
    required int pauseAfterMs,
  }) {
    return NarrationMetadata(
      id: 'meta-$segmentId',
      segmentId: segmentId,
      mood: mood,
      intensity: 0.7,
      rateMultiplier: rateMultiplier,
      pitchAdjustment: 0.0,
      pauseAfterMs: pauseAfterMs,
      source: NarrationSource.ruleBased,
      confidence: 0.75,
      analysisVersion: 'stub-v1',
      updatedAt: baseTime,
    );
  }

  Future<
    ({
      ProviderContainer container,
      AppDatabase db,
      FakeTtsAdapter tts,
      Book book,
      List<TextSegment> segments,
    })
  >
  createHarness({
    FakeTtsAdapter? tts,
    StoryContextAnalyzer? analyzer,
  }) async {
    final AppDatabase db = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      inMemory: true,
    );
    await db.database;

    final Book book = makeBook();
    final List<TextSegment> segments = makeSegments();
    await BookDao(db).insertBook(book);
    await SegmentDao(db).insertSegmentsBatch(segments);

    final FakeTtsAdapter fakeTts = tts ?? FakeTtsAdapter();
    final StoryContextAnalyzer activeAnalyzer =
        analyzer ??
        _StubAnalyzer(<String, NarrationMetadata>{
          'seg-0': makeMeta(
            'seg-0',
            mood: NarrationMood.calm,
            rateMultiplier: 1.0,
            pauseAfterMs: 30,
          ),
          'seg-1': makeMeta(
            'seg-1',
            mood: NarrationMood.action,
            rateMultiplier: 1.12,
            pauseAfterMs: 30,
          ),
          'seg-2': makeMeta(
            'seg-2',
            mood: NarrationMood.emotional,
            rateMultiplier: 0.88,
            pauseAfterMs: 30,
          ),
        });

    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(db),
        ttsAdapterProvider.overrideWithValue(fakeTts),
        storyContextAnalyzerProvider.overrideWithValue(activeAnalyzer),
      ],
    );

    return (
      container: container,
      db: db,
      tts: fakeTts,
      book: book,
      segments: segments,
    );
  }

  Future<void> waitUntil(
    bool Function() predicate, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final DateTime deadline = DateTime.now().add(timeout);
    while (!predicate()) {
      if (DateTime.now().isAfter(deadline)) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('plays segments, auto-advances on completion, completes book, and persists progress', () async {
    final harness = await createHarness();
    addTearDown(() async {
      harness.container.dispose();
      await harness.db.close();
    });

    final NarrationController controller = harness.container.read(
      narrationControllerProvider.notifier,
    );

    await controller.loadBook(harness.book, harness.segments);
    expect(harness.container.read(narrationControllerProvider).hasActiveBook, isTrue);
    expect(harness.container.read(narrationControllerProvider).status, PlaybackStatus.idle);

    await controller.play();
    expect(harness.container.read(narrationControllerProvider).isPlaying, isTrue);
    expect(harness.tts.spokenTexts, <String>[harness.segments[0].content]);

    // Complete segment 0 -> should auto-advance to segment 1 after pause.
    final int revBefore = harness.container.read(progressRevisionProvider);
    harness.tts.emitComplete();
    await waitUntil(() => harness.tts.spokenTexts.length >= 2);

    PlaybackState state = harness.container.read(narrationControllerProvider);
    expect(state.currentIndex, 1);
    expect(state.isPlaying, isTrue);
    expect(harness.tts.spokenTexts.length, 2);
    expect(harness.tts.spokenTexts.last, harness.segments[1].content);
    expect(
      harness.container.read(progressRevisionProvider),
      greaterThan(revBefore),
    );

    // Complete segment 1 -> auto-advance to segment 2.
    harness.tts.emitComplete();
    await waitUntil(() => harness.tts.spokenTexts.length >= 3);
    state = harness.container.read(narrationControllerProvider);
    expect(state.currentIndex, 2);
    expect(harness.tts.spokenTexts.last, harness.segments[2].content);

    // Complete final segment 2 -> PlaybackStatus.completed & progress 1.0 persisted.
    final int revBeforeComplete = harness.container.read(
      progressRevisionProvider,
    );
    harness.tts.emitComplete();
    await waitUntil(
      () =>
          harness.container.read(narrationControllerProvider).status ==
              PlaybackStatus.completed &&
          harness.container.read(progressRevisionProvider) > revBeforeComplete,
    );
    state = harness.container.read(narrationControllerProvider);
    expect(state.status, PlaybackStatus.completed);
    expect(state.progressPercent, 1.0);

    final ReadingProgress? saved = await ProgressDao(
      harness.db,
    ).getProgressForBook(harness.book.id);
    expect(saved, isNotNull);
    expect(saved!.currentSegmentId, 'seg-2');
    expect(saved.currentSegmentIndex, 2);
    expect(saved.currentPage, 3);
    expect(saved.progressPercent, 1.0);
  });

  test('pause and resume speak remaining substring and preserve exact word highlight offsets', () async {
    final harness = await createHarness();
    addTearDown(() async {
      harness.container.dispose();
      await harness.db.close();
    });

    final NarrationController controller = harness.container.read(
      narrationControllerProvider.notifier,
    );
    await controller.loadBook(harness.book, harness.segments);
    await controller.play();

    const String full = 'The quick brown fox jumps over the lazy dog.';
    // Progress at "brown" -> indices 10..15 in full text.
    harness.tts.emitProgress(10, 15, 'brown');
    PlaybackState state = harness.container.read(narrationControllerProvider);
    expect(full.substring(state.activeWordStart!, state.activeWordEnd!), 'brown');

    // Pause -> should save offset 10 and persist progress.
    await controller.pause();
    state = harness.container.read(narrationControllerProvider);
    expect(state.isPaused, isTrue);
    expect(harness.tts.stopCount, greaterThan(0));

    // Resume -> TTS should speak substring starting from "brown...".
    await controller.resume();
    expect(
      harness.tts.spokenTexts.last,
      'brown fox jumps over the lazy dog.',
    );

    // Resumed progress at "fox" -> relative 6..9 -> absolute 16..19.
    harness.tts.emitProgress(6, 9, 'fox');
    state = harness.container.read(narrationControllerProvider);
    expect(state.activeWordStart, 16);
    expect(state.activeWordEnd, 19);
    expect(full.substring(state.activeWordStart!, state.activeWordEnd!), 'fox');

    // Second pause/resume cycle -> starts from "fox...".
    await controller.pause();
    await controller.resume();
    expect(harness.tts.spokenTexts.last, 'fox jumps over the lazy dog.');

    // Progress at "lazy" -> relative 19..23 -> absolute 35..39.
    harness.tts.emitProgress(19, 23, 'lazy');
    state = harness.container.read(narrationControllerProvider);
    expect(full.substring(state.activeWordStart!, state.activeWordEnd!), 'lazy');
  });

  test('pause before any progress callback falls back cleanly to segment start on resume', () async {
    final harness = await createHarness();
    addTearDown(() async {
      harness.container.dispose();
      await harness.db.close();
    });

    final NarrationController controller = harness.container.read(
      narrationControllerProvider.notifier,
    );
    await controller.loadBook(harness.book, harness.segments);
    await controller.play();

    await controller.pause();
    await controller.resume();

    expect(harness.tts.spokenTexts.last, harness.segments[0].content);
  });

  test('supports nextSegment, previousSegment, jumpToSegment, stop, and onBookDeleted', () async {
    final harness = await createHarness();
    addTearDown(() async {
      harness.container.dispose();
      await harness.db.close();
    });

    final NarrationController controller = harness.container.read(
      narrationControllerProvider.notifier,
    );
    await controller.loadBook(harness.book, harness.segments, autoPlay: true);
    expect(harness.container.read(narrationControllerProvider).currentIndex, 0);

    await controller.nextSegment();
    expect(harness.container.read(narrationControllerProvider).currentIndex, 1);
    expect(harness.container.read(narrationControllerProvider).isPlaying, isTrue);

    await controller.previousSegment();
    expect(harness.container.read(narrationControllerProvider).currentIndex, 0);
    expect(harness.container.read(narrationControllerProvider).isPlaying, isTrue);

    await controller.jumpToSegment(2, autoPlay: false);
    PlaybackState state = harness.container.read(narrationControllerProvider);
    expect(state.currentIndex, 2);
    expect(state.isPaused, isTrue);

    await controller.stop();
    state = harness.container.read(narrationControllerProvider);
    expect(state.status, PlaybackStatus.stopped);
    expect(state.activeWordStart, isNull);

    await controller.onBookDeleted(harness.book.id);
    state = harness.container.read(narrationControllerProvider);
    expect(state.status, PlaybackStatus.idle);
    expect(state.hasActiveBook, isFalse);
    expect(state.book, isNull);
  });

  test('anti-overlap token guard cancels stale async commands and inter-segment pauses on rapid presses', () async {
    final FakeTtsAdapter slowTts = FakeTtsAdapter(
      stopDelay: const Duration(milliseconds: 25),
      speakDelay: const Duration(milliseconds: 25),
    );
    final harness = await createHarness(
      tts: slowTts,
      analyzer: _StubAnalyzer(<String, NarrationMetadata>{
        'seg-0': makeMeta(
          'seg-0',
          mood: NarrationMood.calm,
          rateMultiplier: 1.0,
          pauseAfterMs: 250,
        ),
        'seg-1': makeMeta(
          'seg-1',
          mood: NarrationMood.action,
          rateMultiplier: 1.1,
          pauseAfterMs: 250,
        ),
        'seg-2': makeMeta(
          'seg-2',
          mood: NarrationMood.emotional,
          rateMultiplier: 0.88,
          pauseAfterMs: 250,
        ),
      }),
    );
    addTearDown(() async {
      harness.container.dispose();
      await harness.db.close();
    });

    final NarrationController controller = harness.container.read(
      narrationControllerProvider.notifier,
    );
    await controller.loadBook(harness.book, harness.segments);

    // Fire rapid overlapping button presses without awaiting intermediate calls.
    final Future<void> f1 = controller.play();
    final Future<void> f2 = controller.jumpToSegment(1, autoPlay: true);
    final Future<void> f3 = controller.jumpToSegment(2, autoPlay: true);
    await Future.wait(<Future<void>>[f1, f2, f3]);

    expect(slowTts.maxConcurrentSpeaks, lessThanOrEqualTo(1));
    expect(harness.container.read(narrationControllerProvider).currentIndex, 2);
    expect(slowTts.spokenTexts, <String>[harness.segments[2].content]);

    // Pause during an inter-segment pause timer -> next segment must NOT fire!
    await controller.jumpToSegment(0, autoPlay: true);
    final int speakCountBeforeComplete = slowTts.spokenTexts.length;
    slowTts.emitComplete(); // Starts 250ms inter-segment pause timer.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await controller.pause(); // Must cancel pending timer!
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(harness.container.read(narrationControllerProvider).isPaused, isTrue);
    expect(harness.container.read(narrationControllerProvider).currentIndex, 0);
    expect(slowTts.spokenTexts.length, speakCountBeforeComplete);
  });

  test('applies Adaptive Pacing ON vs OFF and supports manual rate override', () async {
    final harness = await createHarness();
    addTearDown(() async {
      harness.container.dispose();
      await harness.db.close();
    });

    final NarrationController controller = harness.container.read(
      narrationControllerProvider.notifier,
    );
    await controller.loadBook(harness.book, harness.segments, initialIndex: 1);

    // Segment 1 has action multiplier 1.12; adaptive pacing default ON.
    await controller.play();
    PlaybackState state = harness.container.read(narrationControllerProvider);
    expect(state.adaptivePacingEnabled, isTrue);
    expect(state.effectiveRate, closeTo(1.12, 0.001));
    expect(harness.tts.speechRates.last, closeTo(1.12, 0.001));

    // Manual temporary override takes priority over adaptive multiplier.
    controller.setTemporaryRateOverride(0.85);
    state = harness.container.read(narrationControllerProvider);
    expect(state.userRateOverride, closeTo(0.85, 0.001));
    expect(state.effectiveRate, closeTo(0.85, 0.001));

    // Clear manual override -> returns to adaptive rate.
    controller.setTemporaryRateOverride(null);
    state = harness.container.read(narrationControllerProvider);
    expect(state.userRateOverride, isNull);
    expect(state.effectiveRate, closeTo(1.12, 0.001));

    // Disable adaptive pacing -> persists to SettingsDao and uses flat baseRate.
    await controller.setAdaptivePacing(false);
    await controller.setBaseRate(1.25);
    state = harness.container.read(narrationControllerProvider);
    expect(state.adaptivePacingEnabled, isFalse);
    expect(state.baseRate, closeTo(1.25, 0.001));
    expect(state.effectiveRate, closeTo(1.25, 0.001));

    final UserSettings persisted = await SettingsDao(harness.db).getSettings();
    expect(persisted.adaptivePacingEnabled, isFalse);
    expect(persisted.baseRate, closeTo(1.25, 0.001));
  });

  test('handles TTS engine unavailability and runtime errors gracefully without crashing', () async {
    final FakeTtsAdapter brokenTts = FakeTtsAdapter(failOnInit: true);
    final harness = await createHarness(tts: brokenTts);
    addTearDown(() async {
      harness.container.dispose();
      await harness.db.close();
    });

    final NarrationController controller = harness.container.read(
      narrationControllerProvider.notifier,
    );
    await controller.loadBook(harness.book, harness.segments);
    await controller.play();

    PlaybackState state = harness.container.read(narrationControllerProvider);
    expect(state.status, PlaybackStatus.error);
    expect(state.errorMessage, isNotNull);
    expect(state.errorMessage, isNotEmpty);

    // Recover when TTS becomes available again.
    brokenTts.failOnInit = false;
    await controller.play();
    state = harness.container.read(narrationControllerProvider);
    expect(state.status, PlaybackStatus.playing);
    expect(state.errorMessage, isNull);

    // Runtime TTS error callback moves cleanly to error state.
    brokenTts.emitError('Synthesis stream failed');
    state = harness.container.read(narrationControllerProvider);
    expect(state.status, PlaybackStatus.error);
    expect(state.errorMessage, isNotNull);
  });

  test('auto-pauses cleanly on Android audio focus interruption and falls back when analyzer throws', () async {
    final harness = await createHarness(
      analyzer: _StubAnalyzer(const <String, NarrationMetadata>{}, shouldThrow: true),
    );
    addTearDown(() async {
      harness.container.dispose();
      await harness.db.close();
    });

    final NarrationController controller = harness.container.read(
      narrationControllerProvider.notifier,
    );
    await controller.loadBook(harness.book, harness.segments);
    await controller.play();

    // Even though analyzer threw, TTS still plays with safe 1.0x fallback.
    PlaybackState state = harness.container.read(narrationControllerProvider);
    expect(state.isPlaying, isTrue);
    expect(state.currentMetadata?.source, NarrationSource.fallback);
    expect(state.effectiveRate, 1.0);

    // Audio interruption (e.g., phone call or headphones unplugged) pauses playback.
    harness.tts.emitProgress(4, 9, 'quick');
    harness.tts.emitAudioInterruption();
    await waitUntil(
      () => harness.container.read(narrationControllerProvider).isPaused,
    );

    state = harness.container.read(narrationControllerProvider);
    expect(state.isPaused, isTrue);

    // Resuming continues from saved word offset.
    await controller.resume();
    expect(
      harness.tts.spokenTexts.last,
      'quick brown fox jumps over the lazy dog.',
    );
  });

  test(
    'appendSegmentsIfActive appends new OCR segments without stopping playback or resetting currentIndex',
    () async {
      final harness = await createHarness();
      addTearDown(() async {
        harness.container.dispose();
        await harness.db.close();
      });

      final NarrationController controller = harness.container.read(
        narrationControllerProvider.notifier,
      );
      await controller.loadBook(harness.book, harness.segments, autoPlay: true);
      await controller.jumpToSegment(1, autoPlay: true);
      final int stopCountBefore = harness.tts.stopCount;

      final List<TextSegment> extended = <TextSegment>[
        ...harness.segments,
        TextSegment(
          id: 'seg-3',
          bookId: harness.book.id,
          sequenceNo: 3,
          pageNumber: 4,
          paragraphIndex: 3,
          content: 'Newly OCR-extracted paragraph appended live.',
          charCount: 44,
          createdAt: baseTime,
        ),
      ];
      final Book updatedBook = harness.book.copyWith(segmentCount: 4);

      controller.appendSegmentsIfActive(updatedBook, extended);

      final PlaybackState afterAppend = harness.container.read(
        narrationControllerProvider,
      );
      expect(afterAppend.isPlaying, isTrue);
      expect(afterAppend.currentIndex, 1);
      expect(afterAppend.segments.length, 4);
      expect(afterAppend.book?.segmentCount, 4);
      expect(harness.tts.stopCount, stopCountBefore);

      // Ignores different book id or non-growing lists.
      controller.appendSegmentsIfActive(
        makeBook(id: 'other-book'),
        extended,
      );
      expect(
        harness.container.read(narrationControllerProvider).book?.id,
        harness.book.id,
      );
    },
  );

  test(
    'enabling AI analysis evicts cached ruleBased metadata and upgrades currentMetadata to AI',
    () async {
      bool returnAi = false;
      final _DynamicSourceAnalyzer dynamicAnalyzer = _DynamicSourceAnalyzer(
        shouldReturnAi: () => returnAi,
        baseTime: baseTime,
      );
      final harness = await createHarness(analyzer: dynamicAnalyzer);
      addTearDown(() async {
        harness.container.dispose();
        await harness.db.close();
      });

      final NarrationController controller = harness.container.read(
        narrationControllerProvider.notifier,
      );
      await controller.loadBook(harness.book, harness.segments);
      expect(
        harness.container
            .read(narrationControllerProvider)
            .currentMetadata
            ?.source,
        NarrationSource.ruleBased,
      );

      // User enables AI analysis in Settings -> cached ruleBased evicted and upgraded to AI!
      returnAi = true;
      await harness.container
          .read(settingsControllerProvider.notifier)
          .acceptAiConsent(enableAi: true);
      await waitUntil(
        () =>
            harness.container
                .read(narrationControllerProvider)
                .currentMetadata
                ?.source ==
            NarrationSource.ai,
      );
      expect(
        harness.container
            .read(narrationControllerProvider)
            .currentMetadata
            ?.source,
        NarrationSource.ai,
      );

      // refreshAiPacing() works cleanly without throwing.
      await controller.refreshAiPacing();
      expect(
        harness.container
            .read(narrationControllerProvider)
            .currentMetadata
            ?.source,
        NarrationSource.ai,
      );
    },
  );
}

class _DynamicSourceAnalyzer implements StoryContextAnalyzer {
  _DynamicSourceAnalyzer({
    required this.shouldReturnAi,
    required this.baseTime,
  });

  final bool Function() shouldReturnAi;
  final DateTime baseTime;

  @override
  String get analysisVersion => 'dynamic-v1';

  @override
  Future<List<NarrationMetadata>> analyzeWindow({
    required List<TextSegment> segments,
    required int startIndex,
    required int count,
  }) async {
    final bool ai = shouldReturnAi();
    final int end = (startIndex + count).clamp(0, segments.length);
    return <NarrationMetadata>[
      for (int i = startIndex; i < end; i++)
        NarrationMetadata(
          id: 'dyn-${segments[i].id}',
          segmentId: segments[i].id,
          mood: ai ? NarrationMood.tense : NarrationMood.calm,
          intensity: ai ? 0.8 : 0.3,
          rateMultiplier: ai ? 0.92 : 1.0,
          pitchAdjustment: 0.0,
          pauseAfterMs: 300,
          source: ai ? NarrationSource.ai : NarrationSource.ruleBased,
          confidence: 0.85,
          analysisVersion: ai ? 'gemini-v1' : 'rule-v1',
          updatedAt: baseTime,
        ),
    ];
  }
}
