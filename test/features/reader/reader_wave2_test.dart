import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narra/app/theme/app_theme.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/progress_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:narra/features/reader/data/chapter_detector.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/features/reader/presentation/reader_controller.dart';
import 'package:narra/features/reader/presentation/reader_screen.dart';
import 'package:narra/features/reader/presentation/widgets/reader_controls_bar.dart';
import 'package:narra/features/reader/presentation/widgets/reader_segment_tile.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _ControlledFakeTtsAdapter implements TtsAdapter {
  VoidCallback? _onStart;
  final List<String> spokenTexts = <String>[];

  @override
  Future<void> initialize() async {}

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
  Future<List<TtsVoiceInfo>> getAvailableVoices() async =>
      const <TtsVoiceInfo>[];

  @override
  Future<void> dispose() async {}

  @override
  void setOnStart(VoidCallback? callback) => _onStart = callback;

  @override
  void setOnComplete(VoidCallback? callback) {}

  @override
  void setOnCancel(VoidCallback? callback) {}

  @override
  void setOnError(TtsErrorCallback? callback) {}

  @override
  void setOnProgress(TtsProgressCallback? callback) {}

  @override
  void setOnAudioInterruption(VoidCallback? callback) {}
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  int maxAttempts = 40,
}) async {
  for (int i = 0; i < maxAttempts; i++) {
    if (predicate()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pumpIo(WidgetTester tester, {int rounds = 4}) async {
  for (int i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  sqfliteFfiInit();

  testWidgets(
    'Page sync fix: ReaderControlsBar shows active segment page (Hal. 5/964) even when earlier scroll state was page 3',
    (WidgetTester tester) async {
      final DateTime now = DateTime.utc(2026, 12, 23, 21, 0);
      final Book book = Book(
        id: 'book-got-sync',
        title: 'A Game of Thrones',
        author: 'George R. R. Martin',
        sourceUri: 'content://sample/got.pdf',
        localPath: '/nonexistent/got.pdf',
        fileName: 'got.pdf',
        fileSize: 2400000,
        pageCount: 964,
        segmentCount: 4,
        importStatus: BookImportStatus.ready,
        createdAt: now,
        updatedAt: now,
      );
      final List<TextSegment> segments = <TextSegment>[
        TextSegment(
          id: 'got-0',
          bookId: book.id,
          sequenceNo: 0,
          pageNumber: 3,
          paragraphIndex: 0,
          content: 'Hutan utara mulai membeku menjelang senja.',
          charCount: 42,
          createdAt: now,
        ),
        TextSegment(
          id: 'got-1',
          bookId: book.id,
          sequenceNo: 1,
          pageNumber: 4,
          paragraphIndex: 0,
          content: 'Will mengamati bayangan di antara pepohonan pinus.',
          charCount: 50,
          createdAt: now,
        ),
        TextSegment(
          id: 'got-2',
          bookId: book.id,
          sequenceNo: 2,
          pageNumber: 5,
          paragraphIndex: 0,
          content: '“Kita harus kembali,” Gared mendesak di tengah angin dingin.',
          charCount: 60,
          createdAt: now,
        ),
        TextSegment(
          id: 'got-3',
          bookId: book.id,
          sequenceNo: 3,
          pageNumber: 5,
          paragraphIndex: 1,
          segmentType: SegmentType.footnote,
          content: '¹ Penjaga Tembok Utara (Night’s Watch).',
          charCount: 39,
          createdAt: now,
        ),
      ];

      final AppDatabase db = (await tester.runAsync(() async {
        final AppDatabase instance = AppDatabase(
          databaseFactory: databaseFactoryFfi,
          inMemory: true,
        );
        await instance.database;
        await BookDao(instance).insertBook(book);
        await SegmentDao(instance).insertSegmentsBatch(segments);
        await ProgressDao(instance).upsertProgress(
          ReadingProgress(
            id: 'prog-got-1',
            bookId: book.id,
            currentPage: 3,
            currentSegmentId: 'got-0',
            currentSegmentIndex: 0,
            progressPercent: 0.0,
            lastOpenedAt: now,
            updatedAt: now,
          ),
        );
        return instance;
      }))!;

      final _ControlledFakeTtsAdapter fakeTts = _ControlledFakeTtsAdapter();
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(db.close);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(db),
            ttsAdapterProvider.overrideWithValue(fakeTts),
          ],
          child: MaterialApp(home: ReaderScreen(bookId: book.id)),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.byType(ReaderSegmentTile).evaluate().isNotEmpty,
      );
      await _pumpIo(tester);

      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(ReaderScreen)),
      );

      // Start narration directly at segment index 2 (page 5) while ReaderController
      // was still sitting at earlier scroll page 3.
      await tester.runAsync(
        () => container
            .read(narrationControllerProvider.notifier)
            .jumpToSegment(2, autoPlay: true),
      );
      await _pumpIo(tester);

      // Simulate a stale earlier scroll position on ReaderController (page 3):
      // ReaderControlsBar MUST still show active segment's page (Hal. 5/964).
      container
          .read(readerControllerProvider(book.id).notifier)
          .updatePositionFromScroll(0);
      await tester.pump();

      expect(
        find.descendant(
          of: find.byType(ReaderControlsBar),
          matching: find.textContaining('Hal. 5/964'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ReaderControlsBar),
          matching: find.textContaining('Hal. 3/964'),
        ),
        findsNothing,
      );

      // Also verify the footnote segment on page 5 renders its Catatan Kaki card cleanly
      expect(find.text('Catatan Kaki'), findsOneWidget);
      expect(
        find.text('¹ Penjaga Tembok Utara (Night’s Watch).'),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpIo(tester, rounds: 2);
    },
  );

  testWidgets(
    'ReaderSegmentTile renders Footnote / Catatan Kaki card cleanly across Dark, Light, and Sepia themes at 360x640',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final TextSegment footnote = TextSegment(
        id: 'fn-1',
        bookId: 'book-fn',
        sequenceNo: 5,
        pageNumber: 12,
        paragraphIndex: 4,
        segmentType: SegmentType.footnote,
        content: '¹ Sudah makan? (Bahasa Sunda)',
        charCount: 29,
        createdAt: DateTime.utc(2026, 12, 23),
      );

      for (final ReaderThemeMode mode in ReaderThemeMode.values) {
        final ReaderColors colors = ReaderColors.forMode(mode);
        await tester.pumpWidget(
          MaterialApp(
            theme: mode == ReaderThemeMode.dark
                ? AppTheme.darkTheme
                : AppTheme.lightTheme,
            home: Scaffold(
              backgroundColor: colors.canvasBackground,
              body: ListView(
                children: <Widget>[
                  ReaderSegmentTile(
                    segment: footnote,
                    readerColors: colors,
                    fontSize: 18,
                    isActive: false,
                    isSpeaking: false,
                    isBookmarked: false,
                    showPageDivider: false,
                    onTap: () {},
                    onLongPress: () {},
                  ),
                  ReaderSegmentTile(
                    segment: footnote,
                    readerColors: colors,
                    fontSize: 20,
                    isActive: true,
                    isSpeaking: true,
                    isBookmarked: true,
                    showPageDivider: false,
                    activeWordStart: 2,
                    activeWordEnd: 7,
                    onTap: () {},
                    onLongPress: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Catatan Kaki'), findsNWidgets(2));
        expect(find.byIcon(Icons.info_outline_rounded), findsNWidgets(2));
        expect(find.text('¹ Sudah makan? (Bahasa Sunda)'), findsNWidgets(2));
        expect(
          find.textContaining('Sudah makan? (Bahasa Sunda)', findRichText: true),
          findsNWidgets(2),
        );
      }
    },
  );

  test('ChapterDetector ignores footnote segments so numbered footnotes never pollute TOC', () {
    final DateTime now = DateTime.utc(2026, 12, 23);
    final List<TextSegment> segments = <TextSegment>[
      TextSegment(
        id: 's0',
        bookId: 'b1',
        sequenceNo: 0,
        pageNumber: 1,
        paragraphIndex: 0,
        content: 'Bab 1: Senja di Bandung',
        charCount: 23,
        createdAt: now,
      ),
      TextSegment(
        id: 's1',
        bookId: 'b1',
        sequenceNo: 1,
        pageNumber: 1,
        paragraphIndex: 1,
        segmentType: SegmentType.footnote,
        content: '1. Sudah makan? (Bahasa Sunda)',
        charCount: 30,
        createdAt: now,
      ),
    ];

    final List<ChapterEntry> chapters = ChapterDetector.detect(segments);
    expect(chapters.length, 1);
    expect(chapters.single.title, 'Bab 1: Senja di Bandung');
  });
}
