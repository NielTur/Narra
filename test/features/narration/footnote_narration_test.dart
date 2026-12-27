import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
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
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _RecordingTtsAdapter implements TtsAdapter {
  final List<String> spokenTexts = <String>[];
  VoidCallback? _onStart;
  VoidCallback? _onComplete;
  TtsProgressCallback? _onProgress;

  @override
  Future<void> initialize() async {}

  @override
  Future<List<TtsVoiceInfo>> getAvailableVoices() async =>
      const <TtsVoiceInfo>[];

  @override
  Future<void> setSpeechRate(double logicalRate) async {}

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
  Future<void> stop() async {}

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
  void setOnAudioInterruption(VoidCallback? callback) {}

  void emitProgress(int start, int end, String word) =>
      _onProgress?.call(start, end, word);

  void emitComplete() => _onComplete?.call();
}

class _FastActionAnalyzer implements StoryContextAnalyzer {
  @override
  String get analysisVersion => 'test-v1';

  @override
  Future<List<NarrationMetadata>> analyzeWindow({
    required List<TextSegment> segments,
    required int startIndex,
    required int count,
  }) async {
    final int end = (startIndex + count).clamp(0, segments.length);
    return <NarrationMetadata>[
      for (int i = startIndex; i < end; i++)
        NarrationMetadata(
          id: 'm-$i',
          segmentId: segments[i].id,
          mood: NarrationMood.action,
          intensity: 0.9,
          rateMultiplier: 1.12,
          pauseAfterMs: 10,
          source: NarrationSource.ruleBased,
          analysisVersion: analysisVersion,
          updatedAt: DateTime.utc(2026, 12, 23),
        ),
    ];
  }
}

void main() {
  sqfliteFfiInit();

  final DateTime now = DateTime.utc(2026, 12, 23, 21, 30, 0);

  Future<
    ({
      AppDatabase db,
      ProviderContainer container,
      _RecordingTtsAdapter tts,
      Book book,
      List<TextSegment> segments,
    })
  >
  setupSession({required bool readFootnotesAloud, bool footnoteAtEnd = false}) async {
    final AppDatabase db = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      inMemory: true,
    );
    await db.database;
    addTearDown(db.close);

    await SettingsDao(db).saveSettings(
      UserSettings.defaults(updatedAt: now).copyWith(
        readFootnotesAloud: readFootnotesAloud,
      ),
    );

    final Book book = Book(
      id: 'book-fn',
      title: 'Sisi Tergelap Surga',
      author: 'Brian Khrisna',
      sourceUri: 'content://test/fn.pdf',
      localPath: '/vault/fn.pdf',
      fileName: 'fn.pdf',
      fileSize: 4096,
      pageCount: 2,
      segmentCount: footnoteAtEnd ? 2 : 3,
      importStatus: BookImportStatus.ready,
      createdAt: now,
      updatedAt: now,
    );

    final List<TextSegment> segments = <TextSegment>[
      TextSegment(
        id: 'fn-seg-0',
        bookId: book.id,
        sequenceNo: 0,
        pageNumber: 1,
        paragraphIndex: 0,
        content: '"Atos tuang?" tanyanya pelan.',
        charCount: 29,
        segmentType: SegmentType.body,
        createdAt: now,
      ),
      TextSegment(
        id: 'fn-seg-1',
        bookId: book.id,
        sequenceNo: 1,
        pageNumber: 1,
        paragraphIndex: 1,
        content: '¹ Sudah makan? (Bahasa Sunda)',
        charCount: 29,
        segmentType: SegmentType.footnote,
        createdAt: now,
      ),
      if (!footnoteAtEnd)
        TextSegment(
          id: 'fn-seg-2',
          bookId: book.id,
          sequenceNo: 2,
          pageNumber: 1,
          paragraphIndex: 2,
          content: 'Ia tersenyum hangat menatap hujan di luar.',
          charCount: 42,
          segmentType: SegmentType.body,
          createdAt: now,
        ),
    ];

    await BookDao(db).insertBook(book);
    await SegmentDao(db).insertSegmentsBatch(segments);

    final _RecordingTtsAdapter tts = _RecordingTtsAdapter();
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(db),
        ttsAdapterProvider.overrideWithValue(tts),
        storyContextAnalyzerProvider.overrideWithValue(_FastActionAnalyzer()),
      ],
    );
    addTearDown(container.dispose);

    return (
      db: db,
      container: container,
      tts: tts,
      book: book,
      segments: segments,
    );
  }

  group('NarrationController footnote handling', () {
    test(
      'speaks footnotes with "Catatan kaki: " lead-in, calm pacing, and aligned word highlights when readFootnotesAloud is true',
      () async {
        final ctx = await setupSession(readFootnotesAloud: true);
        final NarrationController controller = ctx.container.read(
          narrationControllerProvider.notifier,
        );

        await controller.loadBook(ctx.book, ctx.segments, autoPlay: true);
        expect(ctx.tts.spokenTexts, <String>['"Atos tuang?" tanyanya pelan.']);

        // Complete segment 0 -> advances after gentle pause to footnote segment 1.
        ctx.tts.emitComplete();
        await Future<void>.delayed(const Duration(milliseconds: 620));

        final PlaybackState fnState = ctx.container.read(
          narrationControllerProvider,
        );
        expect(fnState.currentIndex, 1);
        expect(fnState.isPlaying, isTrue);
        expect(fnState.currentMetadata?.mood, NarrationMood.calm);
        expect(
          ctx.tts.spokenTexts.last,
          'Catatan kaki: Sudah makan? (Bahasa Sunda)',
        );

        // Progress during lead-in ("Catatan kaki: ") does not misalign highlight.
        ctx.tts.emitProgress(0, 7, 'Catatan');
        expect(
          ctx.container.read(narrationControllerProvider).activeWordStart,
          isNull,
        );

        // Progress on "Sudah" (offset 14..19 in spoken text) maps cleanly to
        // indices 2..7 in displayed content "¹ Sudah makan? (Bahasa Sunda)".
        ctx.tts.emitProgress(14, 19, 'Sudah');
        final PlaybackState highlighted = ctx.container.read(
          narrationControllerProvider,
        );
        expect(highlighted.activeWordStart, 2);
        expect(highlighted.activeWordEnd, 7);
        expect(
          ctx.segments[1].content.substring(
            highlighted.activeWordStart!,
            highlighted.activeWordEnd!,
          ),
          'Sudah',
        );
      },
    );

    test(
      'auto-skips footnote segments during continuous playback when readFootnotesAloud is false',
      () async {
        final ctx = await setupSession(readFootnotesAloud: false);
        final NarrationController controller = ctx.container.read(
          narrationControllerProvider.notifier,
        );

        await controller.loadBook(ctx.book, ctx.segments, autoPlay: true);
        expect(ctx.tts.spokenTexts, <String>['"Atos tuang?" tanyanya pelan.']);

        // Complete body segment 0 -> MUST skip footnote segment 1 directly to body segment 2.
        ctx.tts.emitComplete();
        await Future<void>.delayed(const Duration(milliseconds: 80));

        final PlaybackState nextState = ctx.container.read(
          narrationControllerProvider,
        );
        expect(nextState.currentIndex, 2);
        expect(nextState.isPlaying, isTrue);
        expect(
          ctx.tts.spokenTexts,
          <String>[
            '"Atos tuang?" tanyanya pelan.',
            'Ia tersenyum hangat menatap hujan di luar.',
          ],
        );

        // Explicit jump directly to footnote + autoPlay still plays cleanly without hanging.
        await controller.jumpToSegment(1, autoPlay: true);
        expect(
          ctx.container.read(narrationControllerProvider).currentIndex,
          1,
        );
        expect(
          ctx.tts.spokenTexts.last,
          'Catatan kaki: Sudah makan? (Bahasa Sunda)',
        );
      },
    );

    test(
      'completes cleanly when trailing footnote is skipped with readFootnotesAloud false',
      () async {
        final ctx = await setupSession(
          readFootnotesAloud: false,
          footnoteAtEnd: true,
        );
        final NarrationController controller = ctx.container.read(
          narrationControllerProvider.notifier,
        );

        await controller.loadBook(ctx.book, ctx.segments, autoPlay: true);
        ctx.tts.emitComplete();
        await Future<void>.delayed(const Duration(milliseconds: 80));

        expect(
          ctx.container.read(narrationControllerProvider).status,
          PlaybackStatus.completed,
        );
        expect(ctx.tts.spokenTexts.length, 1);
      },
    );
  });
}
