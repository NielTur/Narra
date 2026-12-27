import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narra/app/theme/app_theme.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/core/utils/text_segmenter.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/bookmark_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/data/pdf_ocr_service.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/presentation/widgets/ocr_progress_dialog.dart';
import 'package:narra/features/reader/domain/bookmark.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeRenderSession implements PdfPageRenderSession {
  _FakeRenderSession({
    required this.pageCount,
    required this.tempDir,
    this.onRenderPage,
  });

  @override
  final int pageCount;

  final Directory tempDir;
  final Future<void> Function(int pageNumber)? onRenderPage;
  final List<String> createdPngPaths = <String>[];
  final List<int> renderedPages = <int>[];
  bool disposed = false;

  @override
  Future<String?> renderPageToTempPng(int pageNumber) async {
    renderedPages.add(pageNumber);
    if (onRenderPage != null) {
      await onRenderPage!(pageNumber);
    }
    final File png = File(p.join(tempDir.path, 'fake_page_$pageNumber.png'));
    await png.writeAsBytes(const <int>[137, 80, 78, 71], flush: true);
    createdPngPaths.add(png.path);
    return png.path;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class _FakePageImageRenderer implements PdfPageImageRenderer {
  _FakePageImageRenderer({
    required this.pageCount,
    required this.tempDir,
    this.onRenderPage,
  });

  final int pageCount;
  final Directory tempDir;
  final Future<void> Function(int pageNumber)? onRenderPage;
  _FakeRenderSession? lastSession;

  @override
  Future<PdfPageRenderSession> open(String localPdfPath) async {
    final _FakeRenderSession session = _FakeRenderSession(
      pageCount: pageCount,
      tempDir: tempDir,
      onRenderPage: onRenderPage,
    );
    lastSession = session;
    return session;
  }
}

class _FakePageOcrEngine implements PageOcrEngine {
  _FakePageOcrEngine(this.pageTextByPageNumber);

  final Map<int, String> pageTextByPageNumber;
  bool closed = false;

  @override
  Future<String> recognizeTextFromImageFile(String imagePath) async {
    final RegExpMatch? match = RegExp(r'fake_page_(\d+)\.png$').firstMatch(
      imagePath,
    );
    final int pageNumber = match != null ? int.parse(match.group(1)!) : 1;
    return pageTextByPageNumber[pageNumber] ?? '';
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory tempRoot;
  late File fakePdfFile;
  late AppDatabase appDb;
  late BookDao bookDao;
  late SegmentDao segmentDao;
  late BookmarkDao bookmarkDao;

  final DateTime baseTime = DateTime.utc(2026, 12, 23, 21, 0, 0);

  Book makeScanBook({
    String id = 'scan-1',
    int pageCount = 4,
    bool isScannedPdf = true,
    int ocrCompletedPages = 0,
    int segmentCount = 0,
  }) {
    return Book(
      id: id,
      title: 'Sisi Tergelap Surga',
      author: 'Brian Khrisna',
      sourceUri: fakePdfFile.uri.toString(),
      localPath: fakePdfFile.path,
      fileName: 'sisi_tergelap_surga.pdf',
      fileSize: 204800,
      pageCount: pageCount,
      segmentCount: segmentCount,
      importStatus: BookImportStatus.ready,
      isScannedPdf: isScannedPdf,
      ocrCompletedPages: ocrCompletedPages,
      createdAt: baseTime,
      updatedAt: baseTime,
    );
  }

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('narra_ocr_test_');
    fakePdfFile = File(p.join(tempRoot.path, 'sisi_tergelap_surga.pdf'));
    await fakePdfFile.writeAsBytes('%PDF-1.7\n%%EOF\n'.codeUnits, flush: true);

    appDb = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      inMemory: true,
    );
    await appDb.database;
    bookDao = BookDao(appDb);
    segmentDao = SegmentDao(appDb);
    bookmarkDao = BookmarkDao(appDb);
  });

  tearDown(() async {
    await appDb.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('full OCR strips watermark & page numbers, detects footnotes, persists segments, and cleans temp PNGs', () async {
    final Book scanBook = makeScanBook(pageCount: 4);
    await bookDao.insertBook(scanBook);

    final _FakePageImageRenderer renderer = _FakePageImageRenderer(
      pageCount: 4,
      tempDir: tempRoot,
    );
    final _FakePageOcrEngine ocrEngine = _FakePageOcrEngine(<int, String>{
      1: 'tidak untuk diperjualbelikan\n\n'
          'V “Kita harus kembali,” Gared mendesak sambil memandangi hujan deras di luar rumah.\n\n'
          'koleksi pribadi\n21',
      2: 'tidak untuk diperjualbelikan\n\n'
          '"Atos tuang?"¹ tanya Ibu dari ambang dapur dengan senyum hangat.\n\n'
          '¹ Sudah makan? (Bahasa Sunda)\n'
          'koleksi pribadi\n22',
      3: 'tidak untuk diperjualbelikan\n\n'
          'Malam semakin larut ketika langkah kaki terdengar di gang sempit pinggiran kota.\n\n'
          'koleksi pribadi\n23',
      4: 'tidak untuk diperjualbelikan\n\n'
          'Cahaya pagi akhirnya menembus celah jendela kayu yang sudah lapuk.\n\n'
          'koleksi pribadi\n24',
    });

    int idSeq = 0;
    final PdfOcrService service = PdfOcrService(
      pageImageRenderer: renderer,
      ocrEngine: ocrEngine,
      textSegmenter: TextSegmenter(
        idGenerator: () => 'ocr-seg-${++idSeq}',
        clock: () => baseTime.add(const Duration(minutes: 5)),
      ),
      bookDao: bookDao,
      segmentDao: segmentDao,
      clock: () => baseTime.add(const Duration(minutes: 5)),
    );

    final List<PdfOcrProgress> progressEvents = <PdfOcrProgress>[];
    final PdfOcrResult? result = await service.runOcrForBook(
      scanBook,
      onProgress: progressEvents.add,
    );

    expect(result, isNotNull);
    expect(result!.wasPartial, isFalse);
    expect(result.processedPages, 4);
    expect(result.totalPages, 4);
    expect(result.removedRepeatedWatermark, isTrue);
    expect(result.footnoteCount, 1);
    expect(result.segmentCount, greaterThanOrEqualTo(5));
    expect(result.book.segmentCount, result.segmentCount);
    expect(progressEvents.last.processedPages, 4);
    expect(progressEvents.last.fraction, closeTo(1.0, 0.001));

    // Persisted segments check
    final List<TextSegment> persisted = await segmentDao.getSegmentsForBook(
      scanBook.id,
    );
    expect(persisted.length, result.segmentCount);

    // Watermark and standalone page numbers stripped everywhere
    for (final TextSegment seg in persisted) {
      expect(
        seg.content.toLowerCase(),
        isNot(contains('tidak untuk diperjualbelikan')),
      );
      expect(seg.content.toLowerCase(), isNot(contains('koleksi pribadi')));
      expect(seg.content.trim(), isNot(matches(RegExp(r'^\d+$'))));
    }

    // Attached Roman prefix 'V ' stripped on page 1
    expect(persisted.first.content, startsWith('“Kita harus kembali,”'));

    // Footnote emitted separately as SegmentType.footnote
    final List<TextSegment> footnotes = persisted
        .where((TextSegment s) => s.segmentType == SegmentType.footnote)
        .toList();
    expect(footnotes.length, 1);
    expect(footnotes.single.pageNumber, 2);
    expect(footnotes.single.content, contains('Sudah makan? (Bahasa Sunda)'));

    // Book row updated in SQLite
    final Book? refreshedBook = await bookDao.getBookById(scanBook.id);
    expect(refreshedBook, isNotNull);
    expect(refreshedBook!.segmentCount, result.segmentCount);

    // Cleanup verification: session disposed, OCR closed, temp PNGs deleted
    expect(renderer.lastSession!.disposed, isTrue);
    expect(ocrEngine.closed, isTrue);
    for (final String pngPath in renderer.lastSession!.createdPngPaths) {
      expect(await File(pngPath).exists(), isFalse);
    }
  });

  test('stopAndKeepPartial saves scanned pages so far and returns wasPartial=true', () async {
    final Book scanBook = makeScanBook(id: 'scan-partial', pageCount: 5);
    await bookDao.insertBook(scanBook);

    final PdfOcrCancellationToken token = PdfOcrCancellationToken();
    final _FakePageImageRenderer renderer = _FakePageImageRenderer(
      pageCount: 5,
      tempDir: tempRoot,
    );
    final _FakePageOcrEngine ocrEngine = _FakePageOcrEngine(<int, String>{
      1: 'Halaman pertama bercerita tentang perjalanan panjang menyusuri lembah berkabut.',
      2: 'Halaman kedua menceritakan pertemuan tak terduga di jembatan kayu tua.',
      3: 'Halaman ketiga tidak boleh ikut dipindai setelah stopAndKeepPartial.',
      4: 'Halaman keempat tidak boleh dipindai.',
      5: 'Halaman kelima tidak boleh dipindai.',
    });

    final PdfOcrService service = PdfOcrService(
      pageImageRenderer: renderer,
      ocrEngine: ocrEngine,
      textSegmenter: TextSegmenter(),
      bookDao: bookDao,
      segmentDao: segmentDao,
    );

    final PdfOcrResult? result = await service.runOcrForBook(
      scanBook,
      cancelToken: token,
      onProgress: (PdfOcrProgress progress) {
        if (progress.processedPages == 2) {
          token.stopAndKeepPartial();
        }
      },
    );

    expect(result, isNotNull);
    expect(result!.wasPartial, isTrue);
    expect(result.processedPages, 2);
    expect(result.totalPages, 5);
    expect(result.segmentCount, 2);

    final List<TextSegment> stored = await segmentDao.getSegmentsForBook(
      scanBook.id,
    );
    expect(stored.length, 2);
    expect(stored.map((TextSegment s) => s.pageNumber), <int?>[1, 2]);
    expect((await bookDao.getBookById(scanBook.id))!.segmentCount, 2);
  });

  test('full cancel aborts cleanly, returns null, and leaves DB untouched', () async {
    final Book scanBook = makeScanBook(id: 'scan-cancel', pageCount: 4);
    await bookDao.insertBook(scanBook);

    final PdfOcrCancellationToken token = PdfOcrCancellationToken();
    final _FakePageImageRenderer renderer = _FakePageImageRenderer(
      pageCount: 4,
      tempDir: tempRoot,
    );
    final _FakePageOcrEngine ocrEngine = _FakePageOcrEngine(<int, String>{
      1: 'Paragraf pertama yang panjang dan cukup untuk melewati batas minimum.',
      2: 'Paragraf kedua yang panjang dan cukup untuk melewati batas minimum.',
    });

    final PdfOcrService service = PdfOcrService(
      pageImageRenderer: renderer,
      ocrEngine: ocrEngine,
      textSegmenter: TextSegmenter(),
      bookDao: bookDao,
      segmentDao: segmentDao,
    );

    final PdfOcrResult? result = await service.runOcrForBook(
      scanBook,
      cancelToken: token,
      onProgress: (PdfOcrProgress progress) {
        if (progress.processedPages == 1) {
          token.cancel();
        }
      },
    );

    expect(result, isNull);
    expect(await segmentDao.countSegmentsForBook(scanBook.id), 0);
    expect((await bookDao.getBookById(scanBook.id))!.segmentCount, 0);
    expect(renderer.lastSession!.disposed, isTrue);
    expect(ocrEngine.closed, isTrue);
  });

  test('completely unreadable scan throws PdfNoTextException and leaves DB untouched', () async {
    final Book scanBook = makeScanBook(id: 'scan-blank', pageCount: 3);
    await bookDao.insertBook(scanBook);

    final _FakePageImageRenderer renderer = _FakePageImageRenderer(
      pageCount: 3,
      tempDir: tempRoot,
    );
    final _FakePageOcrEngine ocrEngine = _FakePageOcrEngine(<int, String>{
      1: '   ',
      2: '...',
      3: '',
    });

    final PdfOcrService service = PdfOcrService(
      pageImageRenderer: renderer,
      ocrEngine: ocrEngine,
      textSegmenter: TextSegmenter(),
      bookDao: bookDao,
      segmentDao: segmentDao,
    );

    await expectLater(
      () => service.runOcrForBook(scanBook),
      throwsA(isA<PdfNoTextException>()),
    );

    expect(await segmentDao.countSegmentsForBook(scanBook.id), 0);
    expect((await bookDao.getBookById(scanBook.id))!.segmentCount, 0);
    expect(renderer.lastSession!.disposed, isTrue);
    expect(ocrEngine.closed, isTrue);
  });

  testWidgets('OcrProgressDialog renders cleanly at 360x640 and supports Simpan & Baca partial stop', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final List<FlutterErrorDetails> errors = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? originalOnError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      errors.add(details);
      originalOnError?.call(details);
    };
    addTearDown(() => FlutterError.onError = originalOnError);

    final Book scanBook = makeScanBook(id: 'scan-dialog', pageCount: 3);
    await tester.runAsync(() => bookDao.insertBook(scanBook));

    final Completer<void> page2Gate = Completer<void>();
    final _FakePageImageRenderer renderer = _FakePageImageRenderer(
      pageCount: 3,
      tempDir: tempRoot,
      onRenderPage: (int pageNumber) async {
        if (pageNumber == 2) {
          await page2Gate.future;
        }
      },
    );
    final _FakePageOcrEngine ocrEngine = _FakePageOcrEngine(<int, String>{
      1: 'Paragraf halaman pertama yang cukup panjang untuk disimpan sebagai hasil OCR parsial.',
      2: 'Paragraf halaman kedua yang selesai sebelum pengguna menekan Simpan & Baca.',
      3: 'Paragraf halaman ketiga tidak akan sempat dipindai.',
    });

    PdfOcrResult? dialogResult;
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          appDatabaseProvider.overrideWithValue(appDb),
          pdfPageImageRendererProvider.overrideWithValue(renderer),
          pageOcrEngineProvider.overrideWithValue(ocrEngine),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Consumer(
            builder: (BuildContext context, WidgetRef ref, Widget? child) {
              return Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      dialogResult = await OcrProgressDialog.showAndRun(
                        context,
                        ref,
                        book: scanBook,
                      );
                    },
                    child: const Text('Start OCR'),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Start OCR'));
    for (int i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(find.text('Ekstrak Teks (OCR Offline)'), findsOneWidget);
    expect(find.textContaining('halaman 1 / 3'), findsOneWidget);
    expect(find.text('Simpan & Baca'), findsOneWidget);
    expect(find.text('Batal'), findsOneWidget);
    expect(errors, isEmpty);

    // Tap 'Simpan & Baca' while page 2 is gated, then release page 2
    await tester.tap(find.text('Simpan & Baca'));
    await tester.pump();
    page2Gate.complete();

    for (int i = 0; i < 15; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 25));
      if (dialogResult != null) break;
    }

    expect(dialogResult, isNotNull);
    expect(dialogResult!.wasPartial, isTrue);
    expect(dialogResult!.processedPages, 2);
    expect(errors, isEmpty);

    // Confirm LibraryController state refreshed with updated segmentCount
    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.text('Start OCR')),
    );
    expect(container.read(pdfOcrProgressProvider), isNull);
    final Book? refreshed = await tester.runAsync<Book?>(
      () => bookDao.getBookById(scanBook.id),
    );
    expect(refreshed!.segmentCount, greaterThan(0));
  });

  test('flushes incrementally every defaultOcrBatchSize (5) pages, strips watermarks across batches, and preserves bookmarks', () async {
    expect(defaultOcrBatchSize, 5);
    final Book scanBook = makeScanBook(id: 'scan-12p', pageCount: 12);
    await bookDao.insertBook(scanBook);

    final Map<int, String> pagesText = <int, String>{
      for (int i = 1; i <= 12; i++)
        i: 'tidak untuk diperjualbelikan\n\n'
            'Halaman ke-$i mengisahkan perjalanan panjang melewati pegunungan berkabut di utara.\n'
            '$i',
    };

    bool bookmarkInsertedAfterBatch1 = false;
    final List<PdfOcrBatchFlushed> flushedBatches = <PdfOcrBatchFlushed>[];

    final _FakePageImageRenderer renderer = _FakePageImageRenderer(
      pageCount: 12,
      tempDir: tempRoot,
      onRenderPage: (int pageNumber) async {
        // Right before page 6 renders, batch 1 (pages 1..5) must already be in DB!
        if (pageNumber == 6 && !bookmarkInsertedAfterBatch1) {
          final List<TextSegment> batch1Segs = await segmentDao
              .getSegmentsForBook(scanBook.id);
          expect(batch1Segs.length, 5);
          await bookmarkDao.insertBookmark(
            Bookmark(
              id: 'bm-batch1',
              bookId: scanBook.id,
              segmentId: batch1Segs.first.id,
              pageNumber: 1,
              label: 'Tanda di batch 1',
              excerpt: batch1Segs.first.content,
              createdAt: baseTime.add(const Duration(minutes: 1)),
            ),
          );
          bookmarkInsertedAfterBatch1 = true;
        }
      },
    );
    final _FakePageOcrEngine ocrEngine = _FakePageOcrEngine(pagesText);

    final PdfOcrService service = PdfOcrService(
      pageImageRenderer: renderer,
      ocrEngine: ocrEngine,
      textSegmenter: TextSegmenter(),
      bookDao: bookDao,
      segmentDao: segmentDao,
    );

    final PdfOcrResult? result = await service.runOcrForBook(
      scanBook,
      onBatchFlushed: flushedBatches.add,
    );

    expect(result, isNotNull);
    expect(result!.wasPartial, isFalse);
    expect(result.processedPages, 12);
    expect(result.totalPages, 12);
    expect(result.segmentCount, 12);
    expect(result.removedRepeatedWatermark, isTrue);
    expect(bookmarkInsertedAfterBatch1, isTrue);

    // Must flush at pages 5, 10, and 12
    expect(
      flushedBatches.map((PdfOcrBatchFlushed b) => b.flushedPages).toList(),
      <int>[5, 10, 12],
    );
    expect(
      flushedBatches.map((PdfOcrBatchFlushed b) => b.totalSegmentCount).toList(),
      <int>[5, 10, 12],
    );

    // Contiguous sequence numbers and clean text across all 12 pages (incl. 2-page tail)
    final List<TextSegment> allSegments = await segmentDao.getSegmentsForBook(
      scanBook.id,
    );
    expect(allSegments.length, 12);
    expect(
      allSegments.map((TextSegment s) => s.sequenceNo).toList(),
      List<int>.generate(12, (int i) => i),
    );
    for (final TextSegment seg in allSegments) {
      expect(seg.content.toLowerCase(), isNot(contains('diperjualbelikan')));
    }

    // Bookmark placed during batch 1 MUST remain 100% preserved!
    final List<Bookmark> keptBookmarks = await bookmarkDao.getBookmarksForBook(
      scanBook.id,
    );
    expect(keptBookmarks.length, 1);
    expect(keptBookmarks.single.id, 'bm-batch1');

    final Book refreshed = (await bookDao.getBookById(scanBook.id))!;
    expect(refreshed.isScannedPdf, isTrue);
    expect(refreshed.ocrCompletedPages, 12);
    expect(refreshed.isOcrComplete, isTrue);
  });

  test('resumes OCR from book.ocrCompletedPages + 1 without re-scanning prior pages or losing bookmarks, and short-circuits when already complete', () async {
    final Book scanBook = makeScanBook(id: 'scan-resume', pageCount: 8);
    await bookDao.insertBook(scanBook);

    final Map<int, String> pagesText = <int, String>{
      for (int i = 1; i <= 8; i++)
        i: 'Cerita halaman nomor $i dengan kalimat lengkap untuk narasi suara.',
    };

    // Pass 1: stop after page 3 with stopAndKeepPartial
    final PdfOcrCancellationToken token1 = PdfOcrCancellationToken();
    final _FakePageImageRenderer renderer1 = _FakePageImageRenderer(
      pageCount: 8,
      tempDir: tempRoot,
    );
    final PdfOcrService service1 = PdfOcrService(
      pageImageRenderer: renderer1,
      ocrEngine: _FakePageOcrEngine(pagesText),
      textSegmenter: TextSegmenter(),
      bookDao: bookDao,
      segmentDao: segmentDao,
    );

    final PdfOcrResult? pass1 = await service1.runOcrForBook(
      scanBook,
      cancelToken: token1,
      onProgress: (PdfOcrProgress p) {
        if (p.processedPages == 3) {
          token1.stopAndKeepPartial();
        }
      },
    );
    expect(pass1, isNotNull);
    expect(pass1!.wasPartial, isTrue);
    expect(pass1.processedPages, 3);
    expect(pass1.book.ocrCompletedPages, 3);
    expect(renderer1.lastSession!.renderedPages, <int>[1, 2, 3]);

    // Bookmark on page 2 from pass 1
    final List<TextSegment> pass1Segs = await segmentDao.getSegmentsForBook(
      scanBook.id,
    );
    await bookmarkDao.insertBookmark(
      Bookmark(
        id: 'bm-pass1',
        bookId: scanBook.id,
        segmentId: pass1Segs[1].id,
        pageNumber: 2,
        label: 'Halaman 2',
        excerpt: pass1Segs[1].content,
        createdAt: baseTime,
      ),
    );

    // Pass 2: resume from ocrCompletedPages = 3 -> must start at page 4
    final Book partiallyDone = (await bookDao.getBookById(scanBook.id))!;
    expect(partiallyDone.ocrCompletedPages, 3);

    final _FakePageImageRenderer renderer2 = _FakePageImageRenderer(
      pageCount: 8,
      tempDir: tempRoot,
    );
    final PdfOcrService service2 = PdfOcrService(
      pageImageRenderer: renderer2,
      ocrEngine: _FakePageOcrEngine(pagesText),
      textSegmenter: TextSegmenter(),
      bookDao: bookDao,
      segmentDao: segmentDao,
    );

    final PdfOcrResult? pass2 = await service2.runOcrForBook(partiallyDone);
    expect(pass2, isNotNull);
    expect(pass2!.wasPartial, isFalse);
    expect(pass2.processedPages, 8);
    expect(pass2.totalPages, 8);
    expect(pass2.segmentCount, 8);
    expect(renderer2.lastSession!.renderedPages, <int>[4, 5, 6, 7, 8]);

    final List<TextSegment> finalSegs = await segmentDao.getSegmentsForBook(
      scanBook.id,
    );
    expect(finalSegs.length, 8);
    expect(
      finalSegs.map((TextSegment s) => s.sequenceNo).toList(),
      List<int>.generate(8, (int i) => i),
    );
    expect(
      (await bookmarkDao.getBookmarksForBook(scanBook.id)).single.id,
      'bm-pass1',
    );

    // Pass 3: already complete -> returns immediately without rendering any pages
    final Book completedBook = (await bookDao.getBookById(scanBook.id))!;
    final _FakePageImageRenderer renderer3 = _FakePageImageRenderer(
      pageCount: 8,
      tempDir: tempRoot,
    );
    final PdfOcrService service3 = PdfOcrService(
      pageImageRenderer: renderer3,
      ocrEngine: _FakePageOcrEngine(pagesText),
      textSegmenter: TextSegmenter(),
      bookDao: bookDao,
      segmentDao: segmentDao,
    );
    final PdfOcrResult? pass3 = await service3.runOcrForBook(completedBook);
    expect(pass3, isNotNull);
    expect(pass3!.wasPartial, isFalse);
    expect(pass3.processedPages, 8);
    expect(pass3.segmentCount, 8);
    expect(renderer3.lastSession?.renderedPages ?? const <int>[], isEmpty);
  });

  test('handles blank cover/frontmatter pages mid-book and reverts ocr_completed_pages to 0 if entire scan is blank', () async {
    // Part A: pages 1..5 are blank covers, pages 6..8 contain real text
    final Book coverBook = makeScanBook(id: 'scan-cover-blank', pageCount: 8);
    await bookDao.insertBook(coverBook);

    final PdfOcrService coverService = PdfOcrService(
      pageImageRenderer: _FakePageImageRenderer(pageCount: 8, tempDir: tempRoot),
      ocrEngine: _FakePageOcrEngine(<int, String>{
        1: '',
        2: '   ',
        3: '',
        4: '',
        5: '',
        6: 'Bab Satu dimulai di halaman enam dengan kalimat yang panjang dan jelas.',
        7: 'Halaman tujuh melanjutkan petualangan menuju pelabuhan selatan.',
        8: 'Halaman delapan menutup bab pembuka dengan tenang.',
      }),
      textSegmenter: TextSegmenter(),
      bookDao: bookDao,
      segmentDao: segmentDao,
    );

    final List<PdfOcrBatchFlushed> batches = <PdfOcrBatchFlushed>[];
    final PdfOcrResult? coverRes = await coverService.runOcrForBook(
      coverBook,
      onBatchFlushed: batches.add,
    );
    expect(coverRes, isNotNull);
    expect(coverRes!.processedPages, 8);
    expect(coverRes.segmentCount, 3);
    expect(batches.first.flushedPages, 5);
    expect(batches.first.batchSegmentCount, 0);
    expect(batches.last.flushedPages, 8);
    expect(batches.last.totalSegmentCount, 3);

    // Part B: 8-page scan that is 100% blank -> reverts ocr_completed_pages to 0 and throws PdfNoTextException
    final Book allBlankBook = makeScanBook(id: 'scan-all-blank-8', pageCount: 8);
    await bookDao.insertBook(allBlankBook);

    final PdfOcrService blankService = PdfOcrService(
      pageImageRenderer: _FakePageImageRenderer(pageCount: 8, tempDir: tempRoot),
      ocrEngine: _FakePageOcrEngine(const <int, String>{}),
      textSegmenter: TextSegmenter(),
      bookDao: bookDao,
      segmentDao: segmentDao,
    );

    await expectLater(
      () => blankService.runOcrForBook(allBlankBook),
      throwsA(isA<PdfNoTextException>()),
    );
    final Book reverted = (await bookDao.getBookById(allBlankBook.id))!;
    expect(reverted.ocrCompletedPages, 0);
    expect(reverted.segmentCount, 0);
  });

  test('cancel() after >= 1 batch flush preserves flushed batches and returns partial PdfOcrResult at lastFlushedPage', () async {
    final Book scanBook = makeScanBook(id: 'scan-cancel-after-flush', pageCount: 12);
    await bookDao.insertBook(scanBook);

    final PdfOcrCancellationToken token = PdfOcrCancellationToken();
    final Map<int, String> pagesText = <int, String>{
      for (int i = 1; i <= 12; i++)
        i: 'Paragraf cerita lengkap untuk halaman ke-$i dalam buku hasil scan.',
    };

    final PdfOcrService service = PdfOcrService(
      pageImageRenderer: _FakePageImageRenderer(pageCount: 12, tempDir: tempRoot),
      ocrEngine: _FakePageOcrEngine(pagesText),
      textSegmenter: TextSegmenter(),
      bookDao: bookDao,
      segmentDao: segmentDao,
    );

    final PdfOcrResult? result = await service.runOcrForBook(
      scanBook,
      cancelToken: token,
      onProgress: (PdfOcrProgress p) {
        if (p.processedPages == 7) {
          token.cancel();
        }
      },
    );

    // Batch 1 (pages 1..5) was flushed; unflushed pages 6..7 discarded safely.
    expect(result, isNotNull);
    expect(result!.wasPartial, isTrue);
    expect(result.processedPages, 5);
    expect(result.totalPages, 12);
    expect(result.segmentCount, 5);

    final Book persisted = (await bookDao.getBookById(scanBook.id))!;
    expect(persisted.ocrCompletedPages, 5);
    expect(persisted.segmentCount, 5);
    expect(await segmentDao.countSegmentsForBook(scanBook.id), 5);
  });

  test('PdfrxPageImageRenderer.sweepStaleTempPngs deletes leftover ocr_*.png files without touching other files', () async {
    final Directory ocrDir = Directory(p.join(tempRoot.path, 'narra_ocr_pages'));
    await ocrDir.create(recursive: true);

    final File stale1 = File(p.join(ocrDir.path, 'ocr_12345_p1.png'));
    final File stale2 = File(p.join(ocrDir.path, 'ocr_99999_p42.png'));
    final File unrelated = File(p.join(ocrDir.path, 'keep_me.txt'));
    await stale1.writeAsBytes(const <int>[1, 2, 3]);
    await stale2.writeAsBytes(const <int>[4, 5, 6]);
    await unrelated.writeAsString('do not delete');

    final int deletedCount = await PdfrxPageImageRenderer.sweepStaleTempPngs(
      ocrDir,
    );
    expect(deletedCount, 2);
    expect(await stale1.exists(), isFalse);
    expect(await stale2.exists(), isFalse);
    expect(await unrelated.exists(), isTrue);
  });
}
