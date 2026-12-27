import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/progress_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';
import 'package:narra/features/reader/presentation/reader_controller.dart';
import 'package:narra/features/reader/presentation/reader_screen.dart';
import 'package:narra/features/reader/presentation/widgets/reader_controls_bar.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _SpyTtsAdapter implements TtsAdapter {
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
  }

  @override
  Future<void> stop() async {}

  @override
  Future<List<TtsVoiceInfo>> getAvailableVoices() async =>
      const <TtsVoiceInfo>[];

  @override
  Future<void> dispose() async {}

  @override
  void setOnStart(VoidCallback? callback) {}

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

  Future<({AppDatabase db, Book scanBook})> createSeededScanDb({
    int initialPage = 42,
    int pageCount = 308,
  }) async {
    final AppDatabase db = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      inMemory: true,
    );
    await db.database;

    final DateTime now = DateTime.utc(2026, 12, 23, 19, 0);
    final Book scanBook = Book(
      id: 'book-scan-pdf',
      title: 'Novel Klasik Scan 308 Halaman',
      author: 'Arsip Pribadi',
      sourceUri: 'content://sample/scan-308.pdf',
      localPath: '/nonexistent/scan-308.pdf',
      fileName: 'scan-308.pdf',
      fileSize: 28000000,
      pageCount: pageCount,
      segmentCount: 0,
      importStatus: BookImportStatus.ready,
      createdAt: now,
      updatedAt: now,
    );

    await BookDao(db).insertBook(scanBook);
    await ProgressDao(db).upsertProgress(
      ReadingProgress(
        id: 'prog-scan-1',
        bookId: scanBook.id,
        currentPage: initialPage,
        currentSegmentId: null,
        currentSegmentIndex: 0,
        progressPercent: initialPage / pageCount,
        lastOpenedAt: now,
        updatedAt: now,
      ),
    );
    return (db: db, scanBook: scanBook);
  }

  test(
    'ReaderController defaults scan-only book to ReaderViewMode.pdfPage and persists page-based progress',
    () async {
      final ({AppDatabase db, Book scanBook}) seeded =
          await createSeededScanDb(initialPage: 42, pageCount: 308);
      final _SpyTtsAdapter spyTts = _SpyTtsAdapter();
      addTearDown(seeded.db.close);

      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          appDatabaseProvider.overrideWithValue(seeded.db),
          ttsAdapterProvider.overrideWithValue(spyTts),
        ],
      );
      final ProviderSubscription<AsyncValue<ReaderViewState>> sub = container
          .listen(readerControllerProvider(seeded.scanBook.id), (_, _) {});

      final ReaderViewState initial = await container.read(
        readerControllerProvider(seeded.scanBook.id).future,
      );
      expect(initial.isImageOnlyScan, isTrue);
      expect(initial.viewMode, ReaderViewMode.pdfPage);
      expect(initial.currentPage, 42);
      expect(initial.progressPercent, closeTo(42 / 308, 0.0001));

      // Flip pages in PDF Page Mode and verify state updates
      final ReaderController controller = container.read(
        readerControllerProvider(seeded.scanBook.id).notifier,
      );
      controller.updatePositionFromPdfPage(154);

      final ReaderViewState updated = container
          .read(readerControllerProvider(seeded.scanBook.id))
          .requireValue;
      expect(updated.currentPage, 154);
      expect(updated.progressPercent, closeTo(0.5, 0.0001));

      // Dispose triggers safe persistence of pending page change
      sub.close();
      container.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 120));

      final ReadingProgress? persisted = await ProgressDao(
        seeded.db,
      ).getProgressForBook(seeded.scanBook.id);
      expect(persisted, isNotNull);
      expect(persisted!.currentPage, 154);
      expect(persisted.progressPercent, closeTo(0.5, 0.0001));
    },
  );

  testWidgets(
    '360x640 scan-only PDF opens in pdfPage mode, skips autoPlay, shows honest footer, explains OCR/watermark in Mode Teks, and guards bookmarks without overflow',
    (WidgetTester tester) async {
      final ({AppDatabase db, Book scanBook}) seeded = (await tester.runAsync(
        () => createSeededScanDb(initialPage: 42, pageCount: 308),
      ))!;
      final _SpyTtsAdapter spyTts = _SpyTtsAdapter();

      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(seeded.db.close);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(seeded.db),
            ttsAdapterProvider.overrideWithValue(spyTts),
          ],
          child: MaterialApp(
            home: ReaderScreen(
              bookId: seeded.scanBook.id,
              autoPlay: true, // Must be ignored safely for scan-only PDFs
            ),
          ),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.byType(ReaderControlsBar).evaluate().isNotEmpty,
      );
      await _pumpIo(tester);

      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(ReaderScreen)),
      );
      final ReaderViewState readerState = container
          .read(readerControllerProvider(seeded.scanBook.id))
          .requireValue;

      // Starts in PDF Page Mode, never invokes TTS even with autoPlay: true
      expect(readerState.viewMode, ReaderViewMode.pdfPage);
      expect(readerState.currentPage, 42);
      expect(spyTts.spokenTexts, isEmpty);
      expect(container.read(narrationControllerProvider).isPlaying, isFalse);

      // Honest PDF-scan footer without dead TTS transport controls + OCR trigger
      expect(find.text('Mode Halaman PDF · Hal. 42 / 308'), findsOneWidget);
      expect(
        find.text('Narasi suara tidak tersedia (PDF scan)'),
        findsOneWidget,
      );
      expect(find.text('OCR'), findsOneWidget);
      expect(
        find.byTooltip('Ekstrak teks dengan OCR offline'),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ReaderControlsBar),
          matching: find.byIcon(Icons.play_arrow_rounded),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(ReaderControlsBar),
          matching: find.byIcon(Icons.skip_next_rounded),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(ReaderControlsBar),
          matching: find.byIcon(Icons.open_in_full_rounded),
        ),
        findsNothing,
      );

      // Tapping Bookmark icon on scan-only book shows clear notice without crashing
      await tester.tap(
        find.byTooltip('Bookmark tidak tersedia pada PDF scan'),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Bookmark paragraf membutuhkan teks'),
        findsOneWidget,
      );

      // Switch to Mode Teks -> displays clear OCR & watermark explanation + 2 CTAs
      await tester.tap(find.text('Mode Teks'));
      await tester.pumpAndSettle();
      expect(
        container
            .read(readerControllerProvider(seeded.scanBook.id))
            .requireValue
            .viewMode,
        ReaderViewMode.text,
      );
      expect(
        find.textContaining(
          'Dokumen ini adalah PDF hasil scan (gambar) tanpa lapisan teks. Watermark berulang telah disaring secara otomatis.',
        ),
        findsOneWidget,
      );
      expect(find.text('Ekstrak Teks (OCR Offline)'), findsOneWidget);
      expect(find.text('Buka Mode Halaman PDF'), findsOneWidget);

      // Tapping CTA switches cleanly back to ReaderViewMode.pdfPage
      await tester.tap(find.text('Buka Mode Halaman PDF'));
      await tester.pumpAndSettle();
      expect(
        container
            .read(readerControllerProvider(seeded.scanBook.id))
            .requireValue
            .viewMode,
        ReaderViewMode.pdfPage,
      );

      // Flipping page updates footer readout and persists to SQLite
      container
          .read(readerControllerProvider(seeded.scanBook.id).notifier)
          .updatePositionFromPdfPage(154);
      await tester.runAsync(
        () => container
            .read(readerControllerProvider(seeded.scanBook.id).notifier)
            .persistProgressNow(),
      );
      await _pumpIo(tester);

      expect(find.text('Mode Halaman PDF · Hal. 154 / 308'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);

      final ReadingProgress? saved = await tester.runAsync<ReadingProgress?>(
        () => ProgressDao(seeded.db).getProgressForBook(seeded.scanBook.id),
      );
      expect(saved?.currentPage, 154);
      expect(saved?.progressPercent, closeTo(0.5, 0.0001));

      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpIo(tester, rounds: 2);
    },
  );
}
