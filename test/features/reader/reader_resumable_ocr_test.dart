import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narra/core/utils/text_segmenter.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/data/pdf_ocr_service.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/presentation/ocr_job_controller.dart';
import 'package:narra/features/library/presentation/widgets/ocr_background_banner.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/features/reader/presentation/reader_controller.dart';
import 'package:narra/features/reader/presentation/reader_screen.dart';
import 'package:narra/features/reader/presentation/widgets/reader_segment_tile.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _NoopTtsAdapter implements TtsAdapter {
  @override
  Future<void> initialize() async {}
  @override
  Future<void> setSpeechRate(double logicalRate) async {}
  @override
  Future<void> setPitch(double pitch) async {}
  @override
  Future<void> setVoice(String? voiceName) async {}
  @override
  Future<void> speak(String text) async {}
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

class _FakeRenderSession implements PdfPageRenderSession {
  _FakeRenderSession(this.pageCount);
  @override
  final int pageCount;
  @override
  Future<String?> renderPageToTempPng(int pageNumber) async =>
      '/tmp/fake_page_$pageNumber.png';
  @override
  Future<void> dispose() async {}
}

class _FakeRenderer implements PdfPageImageRenderer {
  _FakeRenderer(this.pageCount);
  final int pageCount;
  @override
  Future<PdfPageRenderSession> open(String localPdfPath) async =>
      _FakeRenderSession(pageCount);
}

class _GatedOcrEngine implements PageOcrEngine {
  _GatedOcrEngine({this.gate});
  final Completer<void>? gate;
  @override
  Future<String> recognizeTextFromImageFile(String imagePath) async {
    if (gate != null && !gate!.isCompleted) {
      await gate!.future;
    }
    return 'Paragraf baru hasil OCR offline dari $imagePath yang cukup panjang untuk disimpan.';
  }

  @override
  Future<void> close() async {}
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

  Future<({AppDatabase db, Book partialBook, List<TextSegment> segments})>
  createPartialOcrBookDb() async {
    final AppDatabase db = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      inMemory: true,
    );
    await db.database;

    final DateTime now = DateTime.utc(2026, 12, 24, 14, 0);
    final Book partialBook = Book(
      id: 'book-partial-ocr',
      title: 'Novel Klasik Scan Sebagian',
      author: 'Penulis Klasik',
      sourceUri: 'content://sample/partial.pdf',
      localPath: '/nonexistent/partial.pdf',
      fileName: 'partial.pdf',
      fileSize: 15000000,
      pageCount: 20,
      segmentCount: 2,
      isScannedPdf: true,
      ocrCompletedPages: 5,
      importStatus: BookImportStatus.ready,
      createdAt: now,
      updatedAt: now,
    );

    final List<TextSegment> segments = <TextSegment>[
      TextSegment(
        id: 'p-seg-0',
        bookId: partialBook.id,
        sequenceNo: 0,
        pageNumber: 1,
        paragraphIndex: 0,
        content: 'Bab 1: Hujan Pertama di Dermaga',
        charCount: 31,
        createdAt: now,
      ),
      TextSegment(
        id: 'p-seg-1',
        bookId: partialBook.id,
        sequenceNo: 1,
        pageNumber: 5,
        paragraphIndex: 0,
        content: 'Angin laut bertiup kencang membawa aroma garam dari kejauhan.',
        charCount: 61,
        createdAt: now,
      ),
    ];

    await BookDao(db).insertBook(partialBook);
    await SegmentDao(db).insertSegmentsBatch(segments);
    return (db: db, partialBook: partialBook, segments: segments);
  }

  test(
    'ReaderController.refreshFromOcrFlush updates segments in-place without losing currentSegmentIndex or viewMode',
    () async {
      final ({AppDatabase db, Book partialBook, List<TextSegment> segments})
      seeded = await createPartialOcrBookDb();
      addTearDown(seeded.db.close);

      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          appDatabaseProvider.overrideWithValue(seeded.db),
          ttsAdapterProvider.overrideWithValue(_NoopTtsAdapter()),
        ],
      );
      addTearDown(container.dispose);

      final ProviderSubscription<AsyncValue<ReaderViewState>> sub = container
          .listen(readerControllerProvider(seeded.partialBook.id), (_, _) {});
      addTearDown(sub.close);

      final ReaderViewState initial = await container.read(
        readerControllerProvider(seeded.partialBook.id).future,
      );
      expect(initial.segments.length, 2);
      expect(initial.viewMode, ReaderViewMode.text);

      final ReaderController ctrl = container.read(
        readerControllerProvider(seeded.partialBook.id).notifier,
      );
      ctrl.updatePositionFromScroll(1);
      expect(
        container
            .read(readerControllerProvider(seeded.partialBook.id))
            .requireValue
            .currentSegmentIndex,
        1,
      );

      // Simulate an OCR batch flush adding page 6..10 segments to SQLite
      final DateTime later = DateTime.utc(2026, 12, 24, 14, 5);
      await SegmentDao(seeded.db).insertSegmentsBatch(<TextSegment>[
        TextSegment(
          id: 'p-seg-2',
          bookId: seeded.partialBook.id,
          sequenceNo: 2,
          pageNumber: 6,
          paragraphIndex: 0,
          content: 'Halaman enam baru saja selesai diekstrak di latar belakang.',
          charCount: 58,
          createdAt: later,
        ),
      ]);
      await BookDao(seeded.db).updateBook(
        seeded.partialBook.copyWith(
          segmentCount: 3,
          ocrCompletedPages: 10,
          updatedAt: later,
        ),
      );

      final ReaderViewState? refreshed = await ctrl.refreshFromOcrFlush();
      expect(refreshed, isNotNull);
      expect(refreshed!.segments.length, 3);
      expect(refreshed.book.ocrCompletedPages, 10);
      expect(refreshed.currentSegmentIndex, 1);
      expect(refreshed.viewMode, ReaderViewMode.text);
    },
  );

  testWidgets(
    '360x640 partial OCR Reader shows top strip, end-of-text footer, 1-tap background resume, and OcrBackgroundBanner with zero overflow',
    (WidgetTester tester) async {
      final ({AppDatabase db, Book partialBook, List<TextSegment> segments})
      seeded = (await tester.runAsync(createPartialOcrBookDb))!;
      final Completer<void> ocrGate = Completer<void>();

      final Directory tempDir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('narra_reader_ocr_test_'),
      ) as Directory;
      final File dummyPdf = File('${tempDir.path}/partial.pdf');
      await tester.runAsync(() => dummyPdf.writeAsString('%PDF-1.4\n'));
      final Book bookWithFile = seeded.partialBook.copyWith(
        localPath: dummyPdf.path,
      );
      await tester.runAsync(() => BookDao(seeded.db).updateBook(bookWithFile));

      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() async {
        if (!ocrGate.isCompleted) ocrGate.complete();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(seeded.db.close);
        await tester.runAsync(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });
      });

      final PdfOcrService fakeOcrService = PdfOcrService(
        pageImageRenderer: _FakeRenderer(20),
        ocrEngine: _GatedOcrEngine(gate: ocrGate),
        textSegmenter: TextSegmenter(),
        bookDao: BookDao(seeded.db),
        segmentDao: SegmentDao(seeded.db),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(seeded.db),
            ttsAdapterProvider.overrideWithValue(_NoopTtsAdapter()),
            pdfOcrServiceProvider.overrideWithValue(fakeOcrService),
          ],
          child: MaterialApp(
            home: ReaderScreen(bookId: seeded.partialBook.id),
          ),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.byType(ReaderSegmentTile).evaluate().isNotEmpty,
      );
      await _pumpIo(tester);

      // Top partial-OCR status strip + resume button visible at 360x640
      expect(find.text('OCR 5/20 hal (25%)'), findsOneWidget);
      expect(find.text('Lanjutkan OCR'), findsAtLeastNWidgets(1));

      // Scroll down to end-of-text partial OCR footer + 1-tap background resume
      await tester.scrollUntilVisible(
        find.text('Lanjutkan di Latar Belakang'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Baru diekstrak 5 / 20 halaman (25%)'),
        findsOneWidget,
      );
      expect(find.text('Lanjutkan di Latar Belakang'), findsOneWidget);

      // Tap 1-tap background resume -> OcrBackgroundBanner appears inside Reader
      await tester.tap(find.text('Lanjutkan di Latar Belakang'));
      await _pumpUntil(
        tester,
        () => find
            .descendant(
              of: find.byType(OcrBackgroundBanner),
              matching: find.textContaining('OCR: Novel Klasik Scan Sebagian'),
            )
            .evaluate()
            .isNotEmpty,
      );

      expect(
        find.descendant(
          of: find.byType(OcrBackgroundBanner),
          matching: find.textContaining('OCR: Novel Klasik Scan Sebagian'),
        ),
        findsOneWidget,
      );

      // Cancel OCR cleanly before teardown
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(ReaderScreen)),
      );
      container.read(ocrJobControllerProvider.notifier).cancelCurrent();
      ocrGate.complete();
      await _pumpIo(tester);

      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpIo(tester, rounds: 2);
    },
  );
}
