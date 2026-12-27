import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/core/utils/text_segmenter.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/data/pdf_import_service.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

/// Default number of OCR'd pages buffered before atomically flushing to SQLite.
const int defaultOcrBatchSize = 5;

/// Live progress snapshot emitted while offline on-device OCR processes a PDF.
class PdfOcrProgress {
  const PdfOcrProgress({
    required this.bookId,
    required this.processedPages,
    required this.totalPages,
    this.extractedPagesWithText = 0,
    this.flushedPages = 0,
    this.totalSegmentsSoFar = 0,
  });

  final String bookId;
  final int processedPages;
  final int totalPages;
  final int extractedPagesWithText;
  final int flushedPages;
  final int totalSegmentsSoFar;

  /// Normalized completion fraction in `[0.0, 1.0]`.
  double get fraction => totalPages > 0
      ? (processedPages / totalPages).clamp(0.0, 1.0).toDouble()
      : 0.0;

  PdfOcrProgress copyWith({
    String? bookId,
    int? processedPages,
    int? totalPages,
    int? extractedPagesWithText,
    int? flushedPages,
    int? totalSegmentsSoFar,
  }) {
    return PdfOcrProgress(
      bookId: bookId ?? this.bookId,
      processedPages: processedPages ?? this.processedPages,
      totalPages: totalPages ?? this.totalPages,
      extractedPagesWithText:
          extractedPagesWithText ?? this.extractedPagesWithText,
      flushedPages: flushedPages ?? this.flushedPages,
      totalSegmentsSoFar: totalSegmentsSoFar ?? this.totalSegmentsSoFar,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PdfOcrProgress &&
        other.bookId == bookId &&
        other.processedPages == processedPages &&
        other.totalPages == totalPages &&
        other.extractedPagesWithText == extractedPagesWithText &&
        other.flushedPages == flushedPages &&
        other.totalSegmentsSoFar == totalSegmentsSoFar;
  }

  @override
  int get hashCode => Object.hash(
    bookId,
    processedPages,
    totalPages,
    extractedPagesWithText,
    flushedPages,
    totalSegmentsSoFar,
  );
}

/// Snapshot emitted each time an OCR page batch is atomically committed to
/// SQLite so Reader, Library, and Home views can refresh incrementally.
class PdfOcrBatchFlushed {
  const PdfOcrBatchFlushed({
    required this.bookId,
    required this.flushedPages,
    required this.totalPages,
    required this.batchSegmentCount,
    required this.totalSegmentCount,
    this.batchFootnoteCount = 0,
    this.removedRepeatedWatermark = false,
  });

  final String bookId;
  final int flushedPages;
  final int totalPages;
  final int batchSegmentCount;
  final int totalSegmentCount;
  final int batchFootnoteCount;
  final bool removedRepeatedWatermark;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PdfOcrBatchFlushed &&
        other.bookId == bookId &&
        other.flushedPages == flushedPages &&
        other.totalPages == totalPages &&
        other.batchSegmentCount == batchSegmentCount &&
        other.totalSegmentCount == totalSegmentCount &&
        other.batchFootnoteCount == batchFootnoteCount &&
        other.removedRepeatedWatermark == removedRepeatedWatermark;
  }

  @override
  int get hashCode => Object.hash(
    bookId,
    flushedPages,
    totalPages,
    batchSegmentCount,
    totalSegmentCount,
    batchFootnoteCount,
    removedRepeatedWatermark,
  );
}

/// Summary payload returned when on-device OCR finishes (full or partial).
class PdfOcrResult {
  const PdfOcrResult({
    required this.book,
    required this.segmentCount,
    required this.footnoteCount,
    required this.processedPages,
    required this.totalPages,
    this.wasPartial = false,
    this.removedRepeatedWatermark = false,
  });

  final Book book;
  final int segmentCount;
  final int footnoteCount;
  final int processedPages;
  final int totalPages;
  final bool wasPartial;
  final bool removedRepeatedWatermark;
}

/// Cooperative cancellation token allowing users to abort OCR cleanly or
/// stop early and persist pages already scanned.
class PdfOcrCancellationToken {
  bool isCancelled = false;
  bool keepPartial = false;

  void cancel() {
    isCancelled = true;
    keepPartial = false;
  }

  void stopAndKeepPartial() {
    isCancelled = true;
    keepPartial = true;
  }
}

/// Active document session capable of rendering individual PDF pages into
/// temporary PNG files for OCR.
abstract class PdfPageRenderSession {
  int get pageCount;

  /// Renders 1-based [pageNumber] to a temporary PNG file and returns its path.
  Future<String?> renderPageToTempPng(int pageNumber);

  Future<void> dispose();
}

/// Abstract PDF page image renderer so unit tests can mock rendering without
/// native PDFium binaries.
abstract class PdfPageImageRenderer {
  Future<PdfPageRenderSession> open(String localPdfPath);
}

/// Abstract on-device OCR engine so unit tests can mock text recognition
/// without native ML Kit binaries.
abstract class PageOcrEngine {
  Future<String> recognizeTextFromImageFile(String imagePath);

  Future<void> close();
}

/// Production [PdfPageImageRenderer] backed by `pdfrx` 2.4.7.
class PdfrxPageImageRenderer implements PdfPageImageRenderer {
  const PdfrxPageImageRenderer({
    this.targetWidthPx = 1400,
    Future<Directory> Function()? tempDirectoryProvider,
  }) : _tempDirectoryProvider = tempDirectoryProvider ?? getTemporaryDirectory;

  final int targetWidthPx;
  final Future<Directory> Function() _tempDirectoryProvider;

  @override
  Future<PdfPageRenderSession> open(String localPdfPath) async {
    await pdfrxFlutterInitialize();

    PdfDocument document;
    try {
      document = await PdfDocument.openFile(
        localPdfPath,
        firstAttemptByEmptyPassword: true,
      );
    } on PdfPasswordException {
      throw const PdfEncryptedException(
        'PDF ini dilindungi kata sandi atau terenkripsi sehingga tidak dapat dipindai OCR.',
      );
    } on PdfException catch (e, st) {
      final String lower = e.message.toLowerCase();
      if (lower.contains('password') || lower.contains('encrypt')) {
        throw const PdfEncryptedException(
          'PDF ini dilindungi kata sandi atau terenkripsi sehingga tidak dapat dipindai OCR.',
        );
      }
      throw PdfImportException(
        'Gagal membuka dokumen PDF untuk OCR: ${e.message}',
        reason: PdfImportErrorReason.corrupted,
        cause: e,
        stackTrace: st,
      );
    } catch (e, st) {
      throw PdfImportException(
        'Gagal membuka dokumen PDF untuk OCR.',
        reason: PdfImportErrorReason.corrupted,
        cause: e,
        stackTrace: st,
      );
    }

    if (document.isEncrypted) {
      await document.dispose();
      throw const PdfEncryptedException(
        'PDF ini terenkripsi sehingga tidak dapat dipindai OCR.',
      );
    }

    final Directory rootTemp = await _tempDirectoryProvider();
    final Directory ocrTempDir = Directory(
      p.join(rootTemp.path, 'narra_ocr_pages'),
    );
    if (!await ocrTempDir.exists()) {
      await ocrTempDir.create(recursive: true);
    } else {
      await sweepStaleTempPngs(ocrTempDir);
    }

    return _PdfrxPageRenderSession(
      document: document,
      tempDir: ocrTempDir,
      targetWidthPx: targetWidthPx,
    );
  }

  /// Sweeps any stale `ocr_*.png` files left behind in [ocrTempDir] (for
  /// example after an OS process kill mid-OCR). Non-matching files are left
  /// untouched.
  static Future<int> sweepStaleTempPngs(Directory ocrTempDir) async {
    if (!await ocrTempDir.exists()) return 0;
    int deleted = 0;
    try {
      await for (final FileSystemEntity entity in ocrTempDir.list(
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final String name = p.basename(entity.path).toLowerCase();
        if (name.startsWith('ocr_') && name.endsWith('.png')) {
          try {
            await entity.delete();
            deleted++;
          } catch (_) {}
        }
      }
    } catch (_) {}
    return deleted;
  }
}

class _PdfrxPageRenderSession implements PdfPageRenderSession {
  _PdfrxPageRenderSession({
    required PdfDocument document,
    required Directory tempDir,
    required this.targetWidthPx,
  }) : _document = document,
       _tempDir = tempDir;

  final PdfDocument _document;
  final Directory _tempDir;
  final int targetWidthPx;

  @override
  int get pageCount => _document.pages.length;

  @override
  Future<String?> renderPageToTempPng(int pageNumber) async {
    if (pageNumber < 1 || pageNumber > _document.pages.length) {
      return null;
    }

    final PdfPage page = _document.pages[pageNumber - 1];
    PdfImage? pdfImage;
    ui.Image? uiImage;
    try {
      final double pageWidth = page.width > 0 ? page.width : 600.0;
      final double pageHeight = page.height > 0 ? page.height : 840.0;
      final double aspectRatio = pageHeight / pageWidth;

      int width = targetWidthPx;
      int height = (width * aspectRatio).round().clamp(400, 2800);
      if (height == 2800 && aspectRatio > 0) {
        width = (height / aspectRatio).round().clamp(400, 2800);
      }

      pdfImage = await page.render(
        width: width,
        height: height,
        fullWidth: width.toDouble(),
        fullHeight: height.toDouble(),
        backgroundColor: 0xFFFFFFFF,
      );
      if (pdfImage == null) return null;

      uiImage = await pdfImage.createImage();
      final ByteData? byteData = await uiImage.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (byteData == null) return null;

      final String fileName =
          'ocr_${DateTime.now().microsecondsSinceEpoch}_p$pageNumber.png';
      final File tempFile = File(p.join(_tempDir.path, fileName));
      await tempFile.writeAsBytes(
        byteData.buffer.asUint8List(),
        flush: true,
      );
      return tempFile.path;
    } finally {
      uiImage?.dispose();
      pdfImage?.dispose();
    }
  }

  @override
  Future<void> dispose() async {
    await _document.dispose();
  }
}

/// Production offline [PageOcrEngine] backed by Google ML Kit Text Recognition
/// (Latin script, 100% on-device).
class MlKitPageOcrEngine implements PageOcrEngine {
  TextRecognizer? _recognizer;

  TextRecognizer _ensureRecognizer() {
    return _recognizer ??= TextRecognizer(
      script: TextRecognitionScript.latin,
    );
  }

  @override
  Future<String> recognizeTextFromImageFile(String imagePath) async {
    final TextRecognizer recognizer = _ensureRecognizer();
    final InputImage inputImage = InputImage.fromFilePath(imagePath);
    final RecognizedText recognized = await recognizer.processImage(inputImage);

    if (recognized.blocks.isEmpty) {
      return recognized.text;
    }

    final List<TextBlock> sortedBlocks = List<TextBlock>.of(recognized.blocks)
      ..sort((TextBlock a, TextBlock b) {
        final int topCmp = a.boundingBox.top.compareTo(b.boundingBox.top);
        if (topCmp != 0) return topCmp;
        return a.boundingBox.left.compareTo(b.boundingBox.left);
      });

    final List<String> blockTexts = <String>[];
    for (final TextBlock block in sortedBlocks) {
      if (block.lines.isNotEmpty) {
        final List<TextLine> sortedLines = List<TextLine>.of(block.lines)
          ..sort((TextLine a, TextLine b) {
            final int topCmp = a.boundingBox.top.compareTo(b.boundingBox.top);
            if (topCmp != 0) return topCmp;
            return a.boundingBox.left.compareTo(b.boundingBox.left);
          });
        final String joined = sortedLines
            .map((TextLine l) => l.text.trim())
            .where((String t) => t.isNotEmpty)
            .join('\n');
        if (joined.isNotEmpty) {
          blockTexts.add(joined);
        }
      } else {
        final String trimmed = block.text.trim();
        if (trimmed.isNotEmpty) {
          blockTexts.add(trimmed);
        }
      }
    }

    return blockTexts.join('\n\n');
  }

  @override
  Future<void> close() async {
    final TextRecognizer? current = _recognizer;
    _recognizer = null;
    if (current != null) {
      await current.close();
    }
  }
}

/// Runs 100% offline on-device OCR across pages of an imported scanned PDF,
/// filters repeated watermarks and Roman/Arabic page numbers, detects novel
/// footnotes, and persists extracted segments to SQLite.
class PdfOcrService {
  PdfOcrService({
    required PdfPageImageRenderer pageImageRenderer,
    required PageOcrEngine ocrEngine,
    required TextSegmenter textSegmenter,
    required BookDao bookDao,
    required SegmentDao segmentDao,
    DateTime Function()? clock,
  }) : _pageImageRenderer = pageImageRenderer,
       _ocrEngine = ocrEngine,
       _textSegmenter = textSegmenter,
       _bookDao = bookDao,
       _segmentDao = segmentDao,
       _clock = clock ?? (() => DateTime.now().toUtc());

  final PdfPageImageRenderer _pageImageRenderer;
  final PageOcrEngine _ocrEngine;
  final TextSegmenter _textSegmenter;
  final BookDao _bookDao;
  final SegmentDao _segmentDao;
  final DateTime Function() _clock;

  static final RegExp _whitespacePattern = RegExp(r'\s+');

  /// Extracts text page-by-page via on-device OCR for [book], resuming from
  /// `book.ocrCompletedPages + 1` and flushing incrementally every [batchSize]
  /// pages via atomic append transactions so existing segments and bookmarks
  /// are always preserved.
  ///
  /// - If `book.ocrCompletedPages >= totalPages`, returns a completed
  ///   [PdfOcrResult] immediately without re-scanning any pages.
  /// - `cancelToken.cancel()` before any batch flush returns `null` leaving
  ///   SQLite untouched; after >= 1 batch flush it preserves committed batches
  ///   and returns `PdfOcrResult(wasPartial: true, processedPages: lastFlushedPage)`.
  /// - `cancelToken.stopAndKeepPartial()` flushes pending scanned pages
  ///   immediately and returns `PdfOcrResult(wasPartial: true, ...)`.
  /// - Blank cover/frontmatter pages advance `ocrCompletedPages` mid-book;
  ///   [PdfNoTextException] is thrown only if end-of-book or partial stop yields
  ///   no readable text, reverting `ocr_completed_pages` to `0` if none existed.
  Future<PdfOcrResult?> runOcrForBook(
    Book book, {
    PdfOcrCancellationToken? cancelToken,
    void Function(PdfOcrProgress progress)? onProgress,
    void Function(PdfOcrBatchFlushed batch)? onBatchFlushed,
    int batchSize = defaultOcrBatchSize,
  }) async {
    final int effectiveBatchSize = batchSize < 1
        ? defaultOcrBatchSize
        : batchSize;

    final File pdfFile = File(book.localPath);
    if (!await pdfFile.exists()) {
      throw const PdfImportException(
        'File PDF lokal tidak ditemukan untuk proses OCR.',
        reason: PdfImportErrorReason.fileNotFound,
      );
    }

    // Fast path: already completed all pages according to book metadata.
    if (book.pageCount > 0 && book.ocrCompletedPages >= book.pageCount) {
      return _buildAlreadyCompletedResult(
        book: book,
        totalPages: book.pageCount,
        onProgress: onProgress,
      );
    }

    PdfPageRenderSession? session;
    try {
      session = await _pageImageRenderer.open(book.localPath);
      final int totalPages = session.pageCount > 0
          ? session.pageCount
          : book.pageCount;

      if (totalPages <= 0) {
        throw const PdfImportException(
          'Dokumen PDF tidak memiliki halaman yang dapat dipindai.',
          reason: PdfImportErrorReason.corrupted,
        );
      }

      final int initialCompletedPages = book.ocrCompletedPages.clamp(
        0,
        totalPages,
      );
      final int startPage = initialCompletedPages + 1;
      if (startPage > totalPages) {
        return _buildAlreadyCompletedResult(
          book: book,
          totalPages: totalPages,
          onProgress: onProgress,
        );
      }

      int nextSequenceNo = await _segmentDao.getNextSequenceNo(book.id);
      final List<TextSegment> priorSegments = nextSequenceNo > 0
          ? await _segmentDao.getSegmentsForBook(book.id)
          : const <TextSegment>[];
      final int initialSegmentCount = priorSegments.length;
      int totalSegmentsPersisted = initialSegmentCount;
      int totalFootnotesPersisted = priorSegments
          .where((TextSegment seg) => seg.isFootnote)
          .length;
      int totalNonWhitespacePersisted = 0;
      for (final TextSegment seg in priorSegments) {
        totalNonWhitespacePersisted += seg.content
            .replaceAll(_whitespacePattern, '')
            .length;
      }

      int lastFlushedPage = initialCompletedPages;
      int processedPages = initialCompletedPages;
      int extractedPagesWithText = 0;
      int batchesFlushedInThisRun = 0;
      bool removedRepeatedWatermark = false;

      final IncrementalPageCleaner cleaner = IncrementalPageCleaner(
        totalDocumentPages: totalPages,
      );
      final List<ExtractedPage> pendingBatch = <ExtractedPage>[];

      Future<void> revertToInitialIfNoPriorText() async {
        if (initialSegmentCount != 0) return;
        if (totalSegmentsPersisted > 0) {
          await _segmentDao.deleteSegmentsForBook(book.id);
        }
        if (lastFlushedPage != initialCompletedPages ||
            totalSegmentsPersisted > 0) {
          await _bookDao.updateOcrProgress(
            bookId: book.id,
            ocrCompletedPages: initialCompletedPages,
            segmentCount: 0,
            pageCount: totalPages,
            isScannedPdf: true,
            updatedAt: _clock().toUtc(),
          );
        }
      }

      Future<void> flushPending({required bool isTerminalFlush}) async {
        if (pendingBatch.isEmpty) return;

        final List<ExtractedPage> batchToFlush = List<ExtractedPage>.of(
          pendingBatch,
        );
        pendingBatch.clear();

        final int batchEndPage = batchToFlush.last.pageNumber;
        final CleanedPagesResult cleaned = cleaner.cleanBatch(batchToFlush);
        if (cleaned.removedRepeatedWatermark) {
          removedRepeatedWatermark = true;
        }

        final DateTime now = _clock().toUtc();
        final List<TextSegment> batchSegments = _textSegmenter.segmentPages(
          bookId: book.id,
          pages: cleaned.pages,
          createdAt: now,
          stripBoilerplate: false,
          detectFootnotes: true,
          startingSequenceNo: nextSequenceNo,
        );

        int batchNonWhitespace = 0;
        int batchFootnotes = 0;
        for (final TextSegment seg in batchSegments) {
          batchNonWhitespace += seg.content
              .replaceAll(_whitespacePattern, '')
              .length;
          if (seg.isFootnote) batchFootnotes++;
        }

        if (isTerminalFlush) {
          final int projectedSegments =
              totalSegmentsPersisted + batchSegments.length;
          final int projectedChars =
              totalNonWhitespacePersisted + batchNonWhitespace;
          if (projectedSegments == 0 ||
              projectedChars < AppLimits.minExtractableTextChars) {
            await revertToInitialIfNoPriorText();
            throw const PdfNoTextException(
              'OCR tidak menemukan teks yang dapat dibaca pada halaman PDF ini. Pastikan gambar halaman cukup jelas dan menggunakan aksara Latin.',
            );
          }
        }

        final ({int totalSegmentCount, int ocrCompletedPages}) committed =
            await _segmentDao.appendOcrBatchAtomic(
              bookId: book.id,
              newSegments: batchSegments,
              ocrCompletedPages: batchEndPage,
              totalPageCount: totalPages,
              isScannedPdf: true,
              updatedAt: now,
            );

        nextSequenceNo += batchSegments.length;
        totalSegmentsPersisted = committed.totalSegmentCount;
        totalFootnotesPersisted += batchFootnotes;
        totalNonWhitespacePersisted += batchNonWhitespace;
        lastFlushedPage = committed.ocrCompletedPages;
        batchesFlushedInThisRun++;

        onBatchFlushed?.call(
          PdfOcrBatchFlushed(
            bookId: book.id,
            flushedPages: lastFlushedPage,
            totalPages: totalPages,
            batchSegmentCount: batchSegments.length,
            totalSegmentCount: totalSegmentsPersisted,
            batchFootnoteCount: batchFootnotes,
            removedRepeatedWatermark: cleaned.removedRepeatedWatermark,
          ),
        );
      }

      Future<PdfOcrResult> buildPartialOrFinalResult({
        required bool forcePartial,
      }) async {
        final Book updatedBook =
            (await _bookDao.getBookById(book.id)) ??
            book.copyWith(
              pageCount: totalPages,
              segmentCount: totalSegmentsPersisted,
              isScannedPdf: true,
              ocrCompletedPages: lastFlushedPage,
              importStatus: BookImportStatus.ready,
              updatedAt: _clock().toUtc(),
            );
        return PdfOcrResult(
          book: updatedBook,
          segmentCount: totalSegmentsPersisted,
          footnoteCount: totalFootnotesPersisted,
          processedPages: lastFlushedPage,
          totalPages: totalPages,
          wasPartial: forcePartial || lastFlushedPage < totalPages,
          removedRepeatedWatermark: removedRepeatedWatermark,
        );
      }

      onProgress?.call(
        PdfOcrProgress(
          bookId: book.id,
          processedPages: processedPages,
          totalPages: totalPages,
          extractedPagesWithText: extractedPagesWithText,
          flushedPages: lastFlushedPage,
          totalSegmentsSoFar: totalSegmentsPersisted,
        ),
      );

      for (int pageNumber = startPage; pageNumber <= totalPages; pageNumber++) {
        if (cancelToken != null && cancelToken.isCancelled) {
          if (!cancelToken.keepPartial) {
            if (batchesFlushedInThisRun == 0) {
              return null;
            }
            return buildPartialOrFinalResult(forcePartial: true);
          }
          break;
        }

        String pageText = '';
        String? tempPngPath;
        try {
          tempPngPath = await session.renderPageToTempPng(pageNumber);
          if (tempPngPath != null && tempPngPath.isNotEmpty) {
            pageText = await _ocrEngine.recognizeTextFromImageFile(tempPngPath);
          }
        } finally {
          if (tempPngPath != null && tempPngPath.isNotEmpty) {
            await _safeDeleteTempFile(tempPngPath);
          }
        }

        processedPages = pageNumber;
        if (pageText.trim().isNotEmpty) {
          extractedPagesWithText++;
        }
        pendingBatch.add(
          ExtractedPage(pageNumber: pageNumber, rawText: pageText),
        );

        final bool hardCancelledMidPage =
            cancelToken != null &&
            cancelToken.isCancelled &&
            !cancelToken.keepPartial;

        if (!hardCancelledMidPage &&
            pendingBatch.length >= effectiveBatchSize &&
            pageNumber < totalPages) {
          await flushPending(isTerminalFlush: false);
        }

        onProgress?.call(
          PdfOcrProgress(
            bookId: book.id,
            processedPages: processedPages,
            totalPages: totalPages,
            extractedPagesWithText: extractedPagesWithText,
            flushedPages: lastFlushedPage,
            totalSegmentsSoFar: totalSegmentsPersisted,
          ),
        );

        // Yield back to UI event loop so progress dialog, background banner,
        // and Cancel/Save buttons remain responsive across 300+ page scans.
        await Future<void>.delayed(Duration.zero);

        if (cancelToken != null && cancelToken.isCancelled) {
          if (!cancelToken.keepPartial) {
            if (batchesFlushedInThisRun == 0) {
              return null;
            }
            return buildPartialOrFinalResult(forcePartial: true);
          }
          break;
        }
      }

      if (pendingBatch.isNotEmpty) {
        await flushPending(isTerminalFlush: true);
        onProgress?.call(
          PdfOcrProgress(
            bookId: book.id,
            processedPages: processedPages,
            totalPages: totalPages,
            extractedPagesWithText: extractedPagesWithText,
            flushedPages: lastFlushedPage,
            totalSegmentsSoFar: totalSegmentsPersisted,
          ),
        );
      } else if (totalSegmentsPersisted == 0 ||
          totalNonWhitespacePersisted < AppLimits.minExtractableTextChars) {
        await revertToInitialIfNoPriorText();
        throw const PdfNoTextException(
          'OCR tidak menemukan teks yang dapat dibaca pada halaman PDF ini. Pastikan gambar halaman cukup jelas dan menggunakan aksara Latin.',
        );
      }

      return buildPartialOrFinalResult(forcePartial: false);
    } on AppException {
      rethrow;
    } catch (e, st) {
      throw PdfImportException(
        'Proses OCR offline gagal diselesaikan.',
        reason: PdfImportErrorReason.extractionFailed,
        cause: e,
        stackTrace: st,
      );
    } finally {
      try {
        await session?.dispose();
      } catch (_) {}
      try {
        await _ocrEngine.close();
      } catch (_) {}
    }
  }

  Future<PdfOcrResult> _buildAlreadyCompletedResult({
    required Book book,
    required int totalPages,
    void Function(PdfOcrProgress progress)? onProgress,
  }) async {
    final List<TextSegment> existingSegments = await _segmentDao
        .getSegmentsForBook(book.id);
    final int footnoteCount = existingSegments
        .where((TextSegment seg) => seg.isFootnote)
        .length;
    final Book refreshedBook =
        (await _bookDao.getBookById(book.id)) ??
        book.copyWith(
          pageCount: totalPages,
          segmentCount: existingSegments.length,
          ocrCompletedPages: totalPages,
        );

    onProgress?.call(
      PdfOcrProgress(
        bookId: book.id,
        processedPages: totalPages,
        totalPages: totalPages,
        flushedPages: totalPages,
        totalSegmentsSoFar: existingSegments.length,
      ),
    );

    return PdfOcrResult(
      book: refreshedBook,
      segmentCount: existingSegments.length,
      footnoteCount: footnoteCount,
      processedPages: totalPages,
      totalPages: totalPages,
      wasPartial: false,
      removedRepeatedWatermark: false,
    );
  }

  Future<void> _safeDeleteTempFile(String path) async {
    try {
      final File file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}

final Provider<PdfPageImageRenderer> pdfPageImageRendererProvider =
    Provider<PdfPageImageRenderer>((ref) {
      return const PdfrxPageImageRenderer();
    });

final Provider<PageOcrEngine> pageOcrEngineProvider = Provider<PageOcrEngine>((
  ref,
) {
  final MlKitPageOcrEngine engine = MlKitPageOcrEngine();
  ref.onDispose(() {
    unawaited(engine.close());
  });
  return engine;
});

/// Live OCR progress for the currently running on-device scan, or `null` when idle.
final StateProvider<PdfOcrProgress?> pdfOcrProgressProvider =
    StateProvider<PdfOcrProgress?>((ref) => null);

final Provider<PdfOcrService> pdfOcrServiceProvider = Provider<PdfOcrService>((
  ref,
) {
  return PdfOcrService(
    pageImageRenderer: ref.watch(pdfPageImageRendererProvider),
    ocrEngine: ref.watch(pageOcrEngineProvider),
    textSegmenter: ref.watch(textSegmenterProvider),
    bookDao: ref.watch(bookDaoProvider),
    segmentDao: ref.watch(segmentDaoProvider),
  );
});
