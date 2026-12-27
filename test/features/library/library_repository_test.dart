import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:narra/core/utils/text_segmenter.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/bookmark_dao.dart';
import 'package:narra/database/daos/progress_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/features/library/data/library_repository.dart';
import 'package:narra/features/library/data/pdf_import_service.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';
import 'package:narra/features/reader/domain/bookmark.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FakePdfExtractor implements PdfExtractor {
  FakePdfExtractor({this.handler});

  Future<ExtractedPdfResult> Function(
    String localPdfPath,
    PdfImportProgressCallback? onProgress,
  )?
  handler;

  @override
  Future<ExtractedPdfResult> extract(
    String localPdfPath, {
    PdfImportProgressCallback? onProgress,
  }) async {
    final handlerFn = handler;
    if (handlerFn != null) {
      return handlerFn(localPdfPath, onProgress);
    }
    onProgress?.call(
      stage: 'Mengekstrak halaman 1 / 2...',
      currentPage: 1,
      totalPages: 2,
    );
    onProgress?.call(
      stage: 'Mengekstrak halaman 2 / 2...',
      currentPage: 2,
      totalPages: 2,
    );
    return ExtractedPdfResult(
      pageCount: 2,
      pages: const <ExtractedPage>[
        ExtractedPage(
          pageNumber: 1,
          rawText:
              'Bab 1: Malam di Pelabuhan.\n\nAngin laut berhembus pelan menyusuri dermaga tua yang redup.',
        ),
        ExtractedPage(
          pageNumber: 2,
          rawText:
              '"Apakah kita harus berangkat sekarang?" tanyanya sambil menatap cakrawala gelap.',
        ),
      ],
      coverPngBytes: Uint8List.fromList(<int>[137, 80, 78, 71, 13, 10, 26, 10]),
      author: 'Nadia Tan',
    );
  }
}

class FakePdfFilePicker implements PdfFilePicker {
  FakePdfFilePicker({this.source});

  PdfImportSource? source;

  @override
  Future<PdfImportSource?> pickPdf() async => source;
}

void main() {
  sqfliteFfiInit();

  late Directory tempRoot;
  late Directory vaultDir;
  late Directory externalDir;
  late AppDatabase appDb;
  late BookDao bookDao;
  late SegmentDao segmentDao;
  late ProgressDao progressDao;
  late BookmarkDao bookmarkDao;
  late FileVaultService vaultService;
  late FakePdfExtractor fakeExtractor;
  late FakePdfFilePicker fakePicker;
  late PdfImportService importService;
  late LibraryRepository repository;

  final Uint8List validPdfBytes = Uint8List.fromList(
    '%PDF-1.7\n1 0 obj\n<< /Type /Catalog >>\nendobj\n%%EOF\n'.codeUnits,
  );

  Future<File> createExternalFile(String name, Uint8List bytes) async {
    final File file = File(p.join(externalDir.path, name));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<List<FileSystemEntity>> listVaultFiles() async {
    if (!await vaultDir.exists()) return const <FileSystemEntity>[];
    return vaultDir
        .list(recursive: true)
        .where((FileSystemEntity e) => e is File)
        .toList();
  }

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('narra_lib_test_');
    vaultDir = Directory(p.join(tempRoot.path, 'vault'));
    externalDir = Directory(p.join(tempRoot.path, 'user_files'));
    await vaultDir.create(recursive: true);
    await externalDir.create(recursive: true);

    appDb = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      inMemory: true,
    );
    await appDb.database;

    bookDao = BookDao(appDb);
    segmentDao = SegmentDao(appDb);
    progressDao = ProgressDao(appDb);
    bookmarkDao = BookmarkDao(appDb);
    vaultService = FileVaultService(supportDirectoryProvider: () async => vaultDir);
    fakeExtractor = FakePdfExtractor();
    fakePicker = FakePdfFilePicker();

    int idCounter = 0;
    importService = PdfImportService(
      fileVaultService: vaultService,
      pdfExtractor: fakeExtractor,
      textSegmenter: TextSegmenter(
        idGenerator: () => 'seg-${++idCounter}',
        clock: () => DateTime.utc(2026, 12, 23, 12, 0, 0),
      ),
      bookDao: bookDao,
      segmentDao: segmentDao,
      progressDao: progressDao,
      idGenerator: () => 'id-${++idCounter}',
      clock: () => DateTime.utc(2026, 12, 23, 12, 0, 0),
    );

    repository = LibraryRepository(
      bookDao: bookDao,
      progressDao: progressDao,
      fileVaultService: vaultService,
      pdfImportService: importService,
      pdfFilePicker: fakePicker,
    );
  });

  tearDown(() async {
    await appDb.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('imports valid PDF with segments, cover thumbnail, progress, and clean title', () async {
    final File sourceFile = await createExternalFile(
      'laskar_pelangi-edisi_baru.pdf',
      validPdfBytes,
    );
    final List<String> progressStages = <String>[];

    final PdfImportResult result = await repository.importPdfSource(
      PdfImportSource(
        fileName: 'laskar_pelangi-edisi_baru.pdf',
        sourceUri: sourceFile.uri.toString(),
        localSourcePath: sourceFile.path,
        knownFileSize: validPdfBytes.length,
        extension: 'pdf',
      ),
      onProgress: ({
        required String stage,
        required int currentPage,
        required int totalPages,
      }) {
        progressStages.add(stage);
      },
    );

    expect(result.book.importStatus, BookImportStatus.ready);
    expect(result.book.title, 'Laskar Pelangi Edisi Baru');
    expect(result.book.author, 'Nadia Tan');
    expect(result.book.pageCount, 2);
    expect(result.book.segmentCount, result.segments.length);
    expect(result.book.segmentCount, greaterThanOrEqualTo(2));
    expect(result.book.coverPath, isNotNull);
    expect(await File(result.book.coverPath!).exists(), isTrue);
    expect(await File(result.book.localPath).exists(), isTrue);
    expect(await vaultService.isInsideVault(result.book.localPath), isTrue);
    expect(result.largeFileWarning, isFalse);
    expect(progressStages, isNotEmpty);

    // Verify DB persistence
    final Book? storedBook = await bookDao.getBookById(result.book.id);
    expect(storedBook, isNotNull);
    expect(storedBook!.isReady, isTrue);

    final List<TextSegment> storedSegments = await segmentDao.getSegmentsForBook(
      result.book.id,
    );
    expect(storedSegments.length, result.segments.length);
    expect(storedSegments.first.pageNumber, 1);

    final ReadingProgress? storedProgress = await progressDao.getProgressForBook(
      result.book.id,
    );
    expect(storedProgress, isNotNull);
    expect(storedProgress!.currentPage, 1);
    expect(storedProgress.progressPercent, 0.0);
  });

  test('imports Android SAF content:// stream when localSourcePath is null and handles missing cover gracefully', () async {
    fakeExtractor.handler = (String localPdfPath, PdfImportProgressCallback? onProgress) async {
      return const ExtractedPdfResult(
        pageCount: 3,
        pages: <ExtractedPage>[
          ExtractedPage(pageNumber: 1, rawText: '   \n\t  '),
          ExtractedPage(
            pageNumber: 2,
            rawText:
                'Halaman pertama berisi gambar, namun halaman kedua memiliki teks narasi yang cukup panjang untuk diekstrak.',
          ),
          ExtractedPage(pageNumber: 3, rawText: ''),
        ],
        coverPngBytes: null,
      );
    };

    bool largeWarningTriggered = false;
    final PdfImportResult result = await repository.importPdfSource(
      PdfImportSource(
        fileName: 'The_Quiet_Harbour.pdf',
        sourceUri: 'content://com.android.providers.downloads/document/42',
        localSourcePath: null,
        openByteStream: () => Stream<List<int>>.value(validPdfBytes),
        knownFileSize: AppLimits.pdfSoftWarningBytes + 2048,
        extension: 'pdf',
      ),
      onLargeFileWarning: (_) => largeWarningTriggered = true,
    );

    expect(result.book.title, 'The Quiet Harbour');
    expect(
      result.book.sourceUri,
      'content://com.android.providers.downloads/document/42',
    );
    expect(result.book.coverPath, isNull);
    expect(result.segments.single.pageNumber, 2);
    expect(result.largeFileWarning, isTrue);
    expect(largeWarningTriggered, isTrue);
  });

  test('watermark-only 10-page scan PDF imports cleanly with segmentCount=0, keeps vault PDF/cover, and flags scan + watermark', () async {
    final File scannedPdf = await createExternalFile(
      'scan_watermark_only.pdf',
      validPdfBytes,
    );
    fakeExtractor.handler =
        (String localPdfPath, PdfImportProgressCallback? onProgress) async {
          return ExtractedPdfResult(
            pageCount: 10,
            pages: List<ExtractedPage>.generate(
              10,
              (int index) => ExtractedPage(
                pageNumber: index + 1,
                rawText:
                    'tidak untuk diperjualbelikan koleksi pribadi\n${index + 1}',
              ),
            ),
            coverPngBytes: Uint8List.fromList(<int>[
              137,
              80,
              78,
              71,
              13,
              10,
              26,
              10,
            ]),
          );
        };

    final PdfImportResult result = await repository.importPdfSource(
      PdfImportSource(
        fileName: 'scan_watermark_only.pdf',
        sourceUri: scannedPdf.uri.toString(),
        localSourcePath: scannedPdf.path,
        extension: 'pdf',
      ),
    );

    expect(result.book.importStatus, BookImportStatus.ready);
    expect(result.book.pageCount, 10);
    expect(result.book.segmentCount, 0);
    expect(result.segments, isEmpty);
    expect(result.isImageOnlyScan, isTrue);
    expect(result.removedRepeatedWatermark, isTrue);
    expect(result.initialProgress.currentPage, 1);
    expect(result.initialProgress.currentSegmentIndex, 0);
    expect(result.initialProgress.currentSegmentId, isNull);
    expect(result.initialProgress.progressPercent, 0.0);

    // Vault PDF and rendered cover are preserved for PDF Page Mode reading.
    expect(await File(result.book.localPath).exists(), isTrue);
    expect(result.book.coverPath, isNotNull);
    expect(await File(result.book.coverPath!).exists(), isTrue);

    final Book? storedBook = await bookDao.getBookById(result.book.id);
    expect(storedBook, isNotNull);
    expect(storedBook!.segmentCount, 0);
    expect(await segmentDao.countSegmentsForBook(result.book.id), 0);

    final ReadingProgress? storedProgress = await progressDao.getProgressForBook(
      result.book.id,
    );
    expect(storedProgress, isNotNull);
    expect(storedProgress!.currentPage, 1);
  });

  test('blank image-only scan PDF without watermark imports cleanly as PDF Scan', () async {
    final File scannedPdf = await createExternalFile('scanned_book.pdf', validPdfBytes);
    fakeExtractor.handler =
        (String localPdfPath, PdfImportProgressCallback? onProgress) async {
          return const ExtractedPdfResult(
            pageCount: 4,
            pages: <ExtractedPage>[
              ExtractedPage(pageNumber: 1, rawText: '   '),
              ExtractedPage(pageNumber: 2, rawText: '12'),
              ExtractedPage(pageNumber: 3, rawText: '\n\n'),
              ExtractedPage(pageNumber: 4, rawText: '   ab  '),
            ],
          );
        };

    final PdfImportResult result = await repository.importPdfSource(
      PdfImportSource(
        fileName: 'scanned_book.pdf',
        sourceUri: scannedPdf.uri.toString(),
        localSourcePath: scannedPdf.path,
        extension: 'pdf',
      ),
    );

    expect(result.book.importStatus, BookImportStatus.ready);
    expect(result.book.segmentCount, 0);
    expect(result.book.pageCount, 4);
    expect(result.segments, isEmpty);
    expect(result.isImageOnlyScan, isTrue);
    expect(result.removedRepeatedWatermark, isFalse);
    expect(await File(result.book.localPath).exists(), isTrue);
    expect(await bookDao.countBooks(), 1);
    expect(await scannedPdf.exists(), isTrue);
  });

  test('normal multi-page text PDF strips repeated watermark and preserves story prose segments', () async {
    final File novelPdf = await createExternalFile('novel_berwatermark.pdf', validPdfBytes);
    fakeExtractor.handler =
        (String localPdfPath, PdfImportProgressCallback? onProgress) async {
          return const ExtractedPdfResult(
            pageCount: 4,
            pages: <ExtractedPage>[
              ExtractedPage(
                pageNumber: 1,
                rawText:
                    'tidak untuk diperjualbelikan koleksi pribadi\n\n'
                    'Di tepi sungai yang tenang, lampu-lampu dermaga mulai menyala satu per satu.\n'
                    '1',
              ),
              ExtractedPage(
                pageNumber: 2,
                rawText:
                    'tidak untuk diperjualbelikan koleksi pribadi\n\n'
                    '"Apakah perahu terakhir sudah berangkat?" tanya Raka dengan nada pelan.\n'
                    '- 2 -',
              ),
              ExtractedPage(
                pageNumber: 3,
                rawText:
                    'tidak untuk diperjualbelikan koleksi pribadi\n\n'
                    'Angin malam membawa aroma hujan dari arah perbukitan utara.\n'
                    'Halaman 3',
              ),
              ExtractedPage(
                pageNumber: 4,
                rawText:
                    'tidak untuk diperjualbelikan koleksi pribadi\n\n'
                    'Ia menutup mantelnya rapat-rapat lalu melangkah menyusuri jalan berbatu.\n'
                    '4 / 4',
              ),
            ],
          );
        };

    final PdfImportResult result = await repository.importPdfSource(
      PdfImportSource(
        fileName: 'novel_berwatermark.pdf',
        sourceUri: novelPdf.uri.toString(),
        localSourcePath: novelPdf.path,
        extension: 'pdf',
      ),
    );

    expect(result.isImageOnlyScan, isFalse);
    expect(result.removedRepeatedWatermark, isTrue);
    expect(result.book.segmentCount, result.segments.length);
    expect(result.segments.length, 4);
    for (final TextSegment segment in result.segments) {
      expect(
        segment.content.toLowerCase(),
        isNot(contains('tidak untuk diperjualbelikan')),
      );
    }
    expect(result.segments.first.content, contains('lampu-lampu dermaga'));
    expect(result.segments[1].content, contains('perahu terakhir'));
    expect(result.segments.last.content, contains('jalan berbatu'));
  });

  test('encrypted PDF throws PdfEncryptedException and cleans up vault copy', () async {
    final File lockedPdf = await createExternalFile('protected.pdf', validPdfBytes);
    fakeExtractor.handler = (String localPdfPath, PdfImportProgressCallback? onProgress) async {
      throw const PdfEncryptedException();
    };

    await expectLater(
      () => repository.importPdfSource(
        PdfImportSource(
          fileName: 'protected.pdf',
          sourceUri: lockedPdf.uri.toString(),
          localSourcePath: lockedPdf.path,
          extension: 'pdf',
        ),
      ),
      throwsA(isA<PdfEncryptedException>()),
    );

    expect(await bookDao.countBooks(), 0);
    expect(await listVaultFiles(), isEmpty);
    expect(await lockedPdf.exists(), isTrue);
  });

  test('corrupted PDF (invalid %PDF- header or parser failure), wrong extension, and oversized PDF reject cleanly', () async {
    // 1. Invalid magic header
    final File badHeaderPdf = await createExternalFile(
      'broken.pdf',
      Uint8List.fromList('NOT A REAL PDF FILE'.codeUnits),
    );
    await expectLater(
      () => repository.importPdfSource(
        PdfImportSource(
          fileName: 'broken.pdf',
          sourceUri: badHeaderPdf.uri.toString(),
          localSourcePath: badHeaderPdf.path,
          extension: 'pdf',
        ),
      ),
      throwsA(
        isA<PdfImportException>().having(
          (PdfImportException e) => e.reason,
          'reason',
          PdfImportErrorReason.corrupted,
        ),
      ),
    );
    expect(await bookDao.countBooks(), 0);
    expect(await listVaultFiles(), isEmpty);

    // 2. Extractor corruption error
    final File corruptBodyPdf = await createExternalFile('corrupt.pdf', validPdfBytes);
    fakeExtractor.handler = (String localPdfPath, PdfImportProgressCallback? onProgress) async {
      throw const PdfImportException(
        'Damaged xref table',
        reason: PdfImportErrorReason.corrupted,
      );
    };
    await expectLater(
      () => repository.importPdfSource(
        PdfImportSource(
          fileName: 'corrupt.pdf',
          sourceUri: corruptBodyPdf.uri.toString(),
          localSourcePath: corruptBodyPdf.path,
          extension: 'pdf',
        ),
      ),
      throwsA(isA<PdfImportException>()),
    );
    expect(await bookDao.countBooks(), 0);
    expect(await listVaultFiles(), isEmpty);

    // 3. Wrong extension
    await expectLater(
      () => repository.importPdfSource(
        const PdfImportSource(
          fileName: 'notes.txt',
          sourceUri: 'file:///notes.txt',
          extension: 'txt',
        ),
      ),
      throwsA(
        isA<PdfImportException>().having(
          (PdfImportException e) => e.reason,
          'reason',
          PdfImportErrorReason.unsupportedFormat,
        ),
      ),
    );

    // 4. Exceeds hard 150 MB limit
    await expectLater(
      () => repository.importPdfSource(
        const PdfImportSource(
          fileName: 'huge.pdf',
          sourceUri: 'file:///huge.pdf',
          knownFileSize: AppLimits.pdfHardLimitBytes + 1,
          extension: 'pdf',
        ),
      ),
      throwsA(
        isA<PdfImportException>().having(
          (PdfImportException e) => e.reason,
          'reason',
          PdfImportErrorReason.fileTooLarge,
        ),
      ),
    );
  });

  test('supports case-insensitive search filtering by title and author', () async {
    final File file1 = await createExternalFile('midnight_archive.pdf', validPdfBytes);
    final File file2 = await createExternalFile('senja_di_pelabuhan.pdf', validPdfBytes);

    fakeExtractor.handler = (String localPdfPath, PdfImportProgressCallback? onProgress) async {
      return const ExtractedPdfResult(
        pageCount: 5,
        pages: <ExtractedPage>[
          ExtractedPage(
            pageNumber: 1,
            rawText: 'Sebuah cerita panjang tentang arsip tengah malam di kota tua.',
          ),
        ],
        title: 'Midnight Archive',
        author: 'Clara Wijaya',
      );
    };
    await repository.importPdfSource(
      PdfImportSource(
        fileName: 'midnight_archive.pdf',
        sourceUri: file1.uri.toString(),
        localSourcePath: file1.path,
        extension: 'pdf',
      ),
    );

    fakeExtractor.handler = (String localPdfPath, PdfImportProgressCallback? onProgress) async {
      return const ExtractedPdfResult(
        pageCount: 8,
        pages: <ExtractedPage>[
          ExtractedPage(
            pageNumber: 1,
            rawText: 'Mentari terbenam perlahan di ujung dermaga yang sepi dan tenang.',
          ),
        ],
        title: 'Senja di Pelabuhan',
        author: 'Budi Santoso',
      );
    };
    await repository.importPdfSource(
      PdfImportSource(
        fileName: 'senja_di_pelabuhan.pdf',
        sourceUri: file2.uri.toString(),
        localSourcePath: file2.path,
        extension: 'pdf',
      ),
    );

    final List<BookWithProgress> all = await repository.getAllBooksWithProgress();
    expect(all.length, 2);

    final List<BookWithProgress> byTitle = await repository
        .getAllBooksWithProgress(searchQuery: 'archive');
    expect(byTitle.length, 1);
    expect(byTitle.single.book.title, 'Midnight Archive');

    final List<BookWithProgress> byAuthor = await repository
        .getAllBooksWithProgress(searchQuery: 'SANTOSO');
    expect(byAuthor.length, 1);
    expect(byAuthor.single.book.title, 'Senja di Pelabuhan');

    final List<BookWithProgress> noMatch = await repository
        .getAllBooksWithProgress(searchQuery: 'nonexistent');
    expect(noMatch, isEmpty);
  });

  test('deleteBook removes DB rows via cascade and vault files without touching original external PDF', () async {
    final File originalExternalPdf = await createExternalFile(
      'keep_my_original.pdf',
      validPdfBytes,
    );

    final PdfImportResult imported = await repository.importPdfSource(
      PdfImportSource(
        fileName: 'keep_my_original.pdf',
        sourceUri: originalExternalPdf.uri.toString(),
        localSourcePath: originalExternalPdf.path,
        extension: 'pdf',
      ),
    );

    final String bookId = imported.book.id;
    await bookmarkDao.insertBookmark(
      Bookmark(
        id: 'bm-del-1',
        bookId: bookId,
        segmentId: imported.segments.first.id,
        pageNumber: 1,
        label: 'Halaman favorit',
        excerpt: imported.segments.first.content,
        createdAt: DateTime.utc(2026, 12, 23, 12, 5, 0),
      ),
    );

    expect(await File(imported.book.localPath).exists(), isTrue);
    expect(await File(imported.book.coverPath!).exists(), isTrue);
    expect(await originalExternalPdf.exists(), isTrue);

    await repository.deleteBook(bookId);

    // Cascade DB cleanup verified
    expect(await bookDao.getBookById(bookId), isNull);
    expect(await segmentDao.countSegmentsForBook(bookId), 0);
    expect(await progressDao.getProgressForBook(bookId), isNull);
    expect(await bookmarkDao.getBookmarksForBook(bookId), isEmpty);

    // Vault copies removed
    expect(await File(imported.book.localPath).exists(), isFalse);
    expect(await File(imported.book.coverPath!).exists(), isFalse);
    expect(await listVaultFiles(), isEmpty);

    // Original external file MUST remain untouched!
    expect(await originalExternalPdf.exists(), isTrue);
    expect(await originalExternalPdf.readAsBytes(), validPdfBytes);
  });
}
