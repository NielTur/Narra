import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narra/app/theme/app_theme.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/data/pdf_ocr_service.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/presentation/library_controller.dart';
import 'package:narra/features/library/presentation/ocr_job_controller.dart';
import 'package:narra/features/library/presentation/widgets/ocr_background_banner.dart';
import 'package:narra/features/library/presentation/widgets/ocr_progress_dialog.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _StubTtsAdapter implements TtsAdapter {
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
  Future<void> speak(String text) async {}
  @override
  Future<void> stop() async {}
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

class _GatedRenderSession implements PdfPageRenderSession {
  _GatedRenderSession({
    required this.pageCount,
    required this.tempDir,
    this.onBeforePage,
  });

  @override
  final int pageCount;
  final Directory tempDir;
  final Future<void> Function(int pageNumber)? onBeforePage;

  @override
  Future<String?> renderPageToTempPng(int pageNumber) async {
    if (onBeforePage != null) {
      await onBeforePage!(pageNumber);
    }
    final File png = File(p.join(tempDir.path, 'bg_page_$pageNumber.png'));
    await png.writeAsBytes(const <int>[137, 80, 78, 71], flush: true);
    return png.path;
  }

  @override
  Future<void> dispose() async {}
}

class _GatedRenderer implements PdfPageImageRenderer {
  _GatedRenderer({
    required this.pageCount,
    required this.tempDir,
    this.onBeforePage,
  });

  final int pageCount;
  final Directory tempDir;
  final Future<void> Function(int pageNumber)? onBeforePage;

  @override
  Future<PdfPageRenderSession> open(String localPdfPath) async {
    return _GatedRenderSession(
      pageCount: pageCount,
      tempDir: tempDir,
      onBeforePage: onBeforePage,
    );
  }
}

class _FakeOcrEngine implements PageOcrEngine {
  @override
  Future<String> recognizeTextFromImageFile(String imagePath) async {
    final RegExpMatch? match = RegExp(r'bg_page_(\d+)\.png$').firstMatch(
      imagePath,
    );
    final int page = match != null ? int.parse(match.group(1)!) : 1;
    return 'Halaman $page berisi narasi novel yang cukup panjang untuk diekstrak secara offline.';
  }

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory tempRoot;
  late Directory vaultDir;
  late Directory externalDir;
  late AppDatabase appDb;
  late BookDao bookDao;
  late SegmentDao segmentDao;
  late FileVaultService vaultService;

  final DateTime now = DateTime.utc(2026, 12, 24, 13, 0, 0);

  Future<Book> seedScanBook({
    required String id,
    required String title,
    int pageCount = 6,
  }) async {
    final File ext = File(p.join(externalDir.path, '$id.pdf'));
    await ext.writeAsBytes('%PDF-1.7\n%%EOF\n'.codeUnits, flush: true);
    final VaultedPdfFile vaulted = await vaultService.importPdfFromFile(
      bookId: id,
      sourceFilePath: ext.path,
    );
    final Book book = Book(
      id: id,
      title: title,
      sourceUri: ext.uri.toString(),
      localPath: vaulted.localPath,
      fileName: '$id.pdf',
      fileSize: vaulted.fileSize,
      pageCount: pageCount,
      segmentCount: 0,
      isScannedPdf: true,
      ocrCompletedPages: 0,
      importStatus: BookImportStatus.ready,
      createdAt: now,
      updatedAt: now,
    );
    await bookDao.insertBook(book);
    return book;
  }

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('narra_ocr_bg_test_');
    vaultDir = Directory(p.join(tempRoot.path, 'vault'));
    externalDir = Directory(p.join(tempRoot.path, 'external'));
    await vaultDir.create(recursive: true);
    await externalDir.create(recursive: true);

    appDb = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      inMemory: true,
    );
    await appDb.database;
    bookDao = BookDao(appDb);
    segmentDao = SegmentDao(appDb);
    vaultService = FileVaultService(
      supportDirectoryProvider: () async => vaultDir,
    );
  });

  tearDown(() async {
    await appDb.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  testWidgets(
    'dialog -> Jalankan di Latar Belakang hands off to OcrBackgroundBanner at 360x640 and supports pause & save',
    (WidgetTester tester) async {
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

      final Book scanBook = (await tester.runAsync(
        () => seedScanBook(
          id: 'bg-book-1',
          title: 'Sisi Tergelap Surga',
          pageCount: 6,
        ),
      ))!;

      final Completer<void> page2Gate = Completer<void>();
      final _GatedRenderer renderer = _GatedRenderer(
        pageCount: 6,
        tempDir: tempRoot,
        onBeforePage: (int page) async {
          if (page == 2) {
            await page2Gate.future;
          }
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(appDb),
            fileVaultServiceProvider.overrideWithValue(vaultService),
            pdfPageImageRendererProvider.overrideWithValue(renderer),
            pageOcrEngineProvider.overrideWithValue(_FakeOcrEngine()),
            ttsAdapterProvider.overrideWithValue(_StubTtsAdapter()),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Consumer(
              builder: (BuildContext context, WidgetRef ref, Widget? child) {
                return Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () {
                        unawaited(
                          OcrProgressDialog.showAndRun(
                            context,
                            ref,
                            book: scanBook,
                          ),
                        );
                      },
                      child: const Text('Launch OCR'),
                    ),
                  ),
                  bottomNavigationBar: const OcrBackgroundBanner(),
                );
              },
            ),
          ),
        ),
      );

      // Banner is hidden while idle
      expect(find.byTooltip('Jeda & simpan OCR'), findsNothing);

      // Open dialog & let page 1 finish, gating at page 2
      await tester.tap(find.text('Launch OCR'));
      for (int i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(find.text('Ekstrak Teks (OCR Offline)'), findsOneWidget);
      expect(find.text('Jalankan di Latar Belakang'), findsOneWidget);
      expect(errors, isEmpty);

      // Tap 'Jalankan di Latar Belakang' -> dialog closes, banner appears
      await tester.tap(find.text('Jalankan di Latar Belakang'));
      await tester.pumpAndSettle();

      expect(find.text('Ekstrak Teks (OCR Offline)'), findsNothing);
      expect(find.textContaining('OCR: Sisi Tergelap Surga'), findsOneWidget);
      expect(find.byTooltip('Jeda & simpan OCR'), findsOneWidget);
      expect(errors, isEmpty);

      // Tap banner pause button -> enters stopping state, release page 2 -> saves partial
      await tester.tap(find.byTooltip('Jeda & simpan OCR'));
      await tester.pump();
      expect(find.text('Menyimpan halaman terakhir...'), findsOneWidget);

      page2Gate.complete();
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.text('Launch OCR')),
      );
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
        if (!container.read(ocrJobControllerProvider).isActive) break;
      }

      final OcrJobState finishedState = container.read(
        ocrJobControllerProvider,
      );
      expect(finishedState.status, OcrJobStatus.pausedPartial);
      expect(finishedState.flushedPages, 2);
      expect(find.byTooltip('Jeda & simpan OCR'), findsNothing);
      expect(errors, isEmpty);

      final Book? updated = await tester.runAsync<Book?>(
        () => bookDao.getBookById(scanBook.id),
      );
      expect(updated!.ocrCompletedPages, 2);
      expect(updated.segmentCount, 2);
    },
  );

  test(
    'single active job guard refuses second book and deleteBook cancels active OCR safely without touching original file',
    () async {
      final Book bookA = await seedScanBook(
        id: 'book-a',
        title: 'Buku Pertama',
        pageCount: 6,
      );
      final Book bookB = await seedScanBook(
        id: 'book-b',
        title: 'Buku Kedua',
        pageCount: 4,
      );

      final Completer<void> page2Gate = Completer<void>();
      final _GatedRenderer renderer = _GatedRenderer(
        pageCount: 6,
        tempDir: tempRoot,
        onBeforePage: (int page) async {
          if (page == 2) {
            await page2Gate.future;
          }
        },
      );

      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          appDatabaseProvider.overrideWithValue(appDb),
          fileVaultServiceProvider.overrideWithValue(vaultService),
          pdfPageImageRendererProvider.overrideWithValue(renderer),
          pageOcrEngineProvider.overrideWithValue(_FakeOcrEngine()),
          ttsAdapterProvider.overrideWithValue(_StubTtsAdapter()),
        ],
      );
      addTearDown(container.dispose);

      // Start OCR on Book A in background
      final Future<PdfOcrResult?> runA = container
          .read(ocrJobControllerProvider.notifier)
          .startOrResumeOcr(bookA.id, startInBackground: true);

      // Wait until page 1 finishes and page 2 is gated
      for (int i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 15));
        if (container.read(ocrJobControllerProvider).processedPages >= 1) {
          break;
        }
      }
      expect(container.read(ocrJobControllerProvider).isRunningFor(bookA.id), isTrue);

      // Attempting to start OCR for Book B while Book A is running returns null
      final PdfOcrResult? refusedB = await container
          .read(ocrJobControllerProvider.notifier)
          .startOrResumeOcr(bookB.id);
      expect(refusedB, isNull);
      expect(container.read(ocrJobControllerProvider).isRunningFor(bookA.id), isTrue);

      // Delete Book A while its OCR is in progress -> must cancel & await teardown cleanly
      final Future<void> deleteFuture = container
          .read(libraryControllerProvider.notifier)
          .deleteBook(bookA.id);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      page2Gate.complete();

      await deleteFuture;
      await runA;

      expect(container.read(ocrJobControllerProvider).isActive, isFalse);
      expect(await bookDao.getBookById(bookA.id), isNull);
      expect(await segmentDao.countSegmentsForBook(bookA.id), 0);
      expect(await File(bookA.localPath).exists(), isFalse);
      // Original external file stays untouched
      expect(await File(p.join(externalDir.path, 'book-a.pdf')).exists(), isTrue);
    },
  );
}
