import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:narra/core/utils/text_segmenter.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/progress_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:uuid/uuid.dart';

/// Callback emitting live progress updates during PDF import and extraction.
typedef PdfImportProgressCallback = void Function({
  required String stage,
  required int currentPage,
  required int totalPages,
});

/// Raw extraction payload returned by a [PdfExtractor].
class ExtractedPdfResult {
  const ExtractedPdfResult({
    required this.pageCount,
    required this.pages,
    this.coverPngBytes,
    this.title,
    this.author,
  });

  final int pageCount;
  final List<ExtractedPage> pages;
  final Uint8List? coverPngBytes;
  final String? title;
  final String? author;
}

/// Platform-neutral representation of a user-picked PDF input.
class PdfImportSource {
  const PdfImportSource({
    required this.fileName,
    required this.sourceUri,
    this.localSourcePath,
    this.openByteStream,
    this.knownFileSize,
    this.extension,
  });

  final String fileName;
  final String sourceUri;
  final String? localSourcePath;
  final Stream<List<int>> Function()? openByteStream;
  final int? knownFileSize;
  final String? extension;

  String? get resolvedExtension {
    final String? explicit = extension?.trim().toLowerCase();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit.startsWith('.') ? explicit.substring(1) : explicit;
    }
    final String ext = p.extension(fileName).trim().toLowerCase();
    if (ext.isEmpty) return null;
    return ext.startsWith('.') ? ext.substring(1) : ext;
  }
}

/// Result returned when a PDF has been validated, vaulted, extracted, and stored.
class PdfImportResult {
  const PdfImportResult({
    required this.book,
    required this.segments,
    required this.initialProgress,
    this.largeFileWarning = false,
    this.isImageOnlyScan = false,
    this.removedRepeatedWatermark = false,
  });

  final Book book;
  final List<TextSegment> segments;
  final ReadingProgress initialProgress;
  final bool largeFileWarning;
  final bool isImageOnlyScan;
  final bool removedRepeatedWatermark;
}

/// Abstract interface for native PDF text extraction and cover thumbnail
/// rendering so unit tests can mock PDF parsing without PDFium binaries.
abstract class PdfExtractor {
  Future<ExtractedPdfResult> extract(
    String localPdfPath, {
    PdfImportProgressCallback? onProgress,
  });
}

/// Abstract file picker interface wrapping `file_picker` 13.x static API.
abstract class PdfFilePicker {
  Future<PdfImportSource?> pickPdf();
}

/// Production [PdfFilePicker] built on `file_picker` 13.6.3 (`FilePicker.pickFile`).
///
/// Properly handles Android SAF `content://` URIs where `PlatformFile.path` is
/// `null` by exposing `PlatformFile.readAsByteStream` and `PlatformFile.uri`.
class DevicePdfFilePicker implements PdfFilePicker {
  const DevicePdfFilePicker();

  @override
  Future<PdfImportSource?> pickPdf() async {
    try {
      final PlatformFile? picked = await FilePicker.pickFile(
        dialogTitle: 'Pilih Buku PDF',
        type: FileType.custom,
        allowedExtensions: const <String>['pdf'],
      );
      if (picked == null) return null;

      int? knownSize = picked.lengthSync();
      if (knownSize == null) {
        try {
          knownSize = await picked.length();
        } catch (_) {
          knownSize = null;
        }
      }

      return PdfImportSource(
        fileName: picked.name.trim().isEmpty ? 'document.pdf' : picked.name,
        sourceUri: picked.uri.toString(),
        localSourcePath: picked.path,
        openByteStream: picked.readAsByteStream,
        knownFileSize: knownSize,
        extension: picked.extension,
      );
    } on AppException {
      rethrow;
    } catch (e, st) {
      throw PdfImportException(
        'Gagal membuka pemilih file PDF.',
        reason: PdfImportErrorReason.unknown,
        cause: e,
        stackTrace: st,
      );
    }
  }
}

/// Production [PdfExtractor] powered by `pdfrx` 2.4.7.
class PdfrxPdfExtractor implements PdfExtractor {
  const PdfrxPdfExtractor();

  @override
  Future<ExtractedPdfResult> extract(
    String localPdfPath, {
    PdfImportProgressCallback? onProgress,
  }) async {
    await pdfrxFlutterInitialize();

    PdfDocument? document;
    try {
      document = await PdfDocument.openFile(
        localPdfPath,
        firstAttemptByEmptyPassword: true,
      );
    } on PdfPasswordException {
      throw const PdfEncryptedException(
        'PDF ini dilindungi kata sandi atau terenkripsi sehingga tidak dapat dibuka oleh NARRA.',
      );
    } on PdfException catch (e, st) {
      final String lower = e.message.toLowerCase();
      if (lower.contains('password') || lower.contains('encrypt')) {
        throw const PdfEncryptedException(
          'PDF ini dilindungi kata sandi atau terenkripsi sehingga tidak dapat dibuka oleh NARRA.',
        );
      }
      throw PdfImportException(
        'Gagal membuka file PDF: ${e.message}',
        reason: PdfImportErrorReason.corrupted,
        cause: e,
        stackTrace: st,
      );
    } catch (e, st) {
      throw PdfImportException(
        'Gagal membuka dokumen PDF.',
        reason: PdfImportErrorReason.corrupted,
        cause: e,
        stackTrace: st,
      );
    }

    try {
      if (document.isEncrypted) {
        throw const PdfEncryptedException(
          'PDF ini terenkripsi atau dilindungi proteksi sehingga tidak dapat diproses oleh NARRA.',
        );
      }

      final int totalPages = document.pages.length;
      if (totalPages <= 0) {
        throw const PdfImportException(
          'Dokumen PDF tidak memiliki halaman yang dapat dibaca.',
          reason: PdfImportErrorReason.corrupted,
        );
      }

      final List<ExtractedPage> extractedPages = <ExtractedPage>[];
      for (int i = 0; i < totalPages; i++) {
        final PdfPage page = document.pages[i];
        final int pageNumber = page.pageNumber;
        onProgress?.call(
          stage: 'Mengekstrak halaman $pageNumber / $totalPages...',
          currentPage: pageNumber,
          totalPages: totalPages,
        );

        final String pageText = await _extractPageText(page);
        extractedPages.add(
          ExtractedPage(pageNumber: pageNumber, rawText: pageText),
        );

        // Yield back to the Flutter event loop so progress indicators and UI
        // animations remain responsive during multi-page extraction.
        await Future<void>.delayed(Duration.zero);
      }

      onProgress?.call(
        stage: 'Membuat sampul buku...',
        currentPage: totalPages,
        totalPages: totalPages,
      );
      final Uint8List? coverBytes = await _renderCoverPng(document.pages.first);

      return ExtractedPdfResult(
        pageCount: totalPages,
        pages: extractedPages,
        coverPngBytes: coverBytes,
      );
    } on AppException {
      rethrow;
    } on PdfPasswordException {
      throw const PdfEncryptedException();
    } on PdfException catch (e, st) {
      throw PdfImportException(
        'Gagal mengekstrak konten PDF: ${e.message}',
        reason: PdfImportErrorReason.extractionFailed,
        cause: e,
        stackTrace: st,
      );
    } catch (e, st) {
      throw PdfImportException(
        'Terjadi kesalahan saat membaca isi PDF.',
        reason: PdfImportErrorReason.extractionFailed,
        cause: e,
        stackTrace: st,
      );
    } finally {
      await document.dispose();
    }
  }

  Future<String> _extractPageText(PdfPage page) async {
    try {
      final PdfPageText structured = await page.loadStructuredText(
        ensureLoaded: true,
      );
      if (structured.fullText.trim().isNotEmpty) {
        return structured.fullText;
      }
    } catch (_) {
      // Fall back to raw text extraction below.
    }

    try {
      final PdfPageRawText? raw = await page.loadText();
      return raw?.fullText ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<Uint8List?> _renderCoverPng(PdfPage firstPage) async {
    PdfImage? pdfImage;
    ui.Image? uiImage;
    try {
      final double pageWidth = firstPage.width > 0 ? firstPage.width : 600.0;
      final double pageHeight = firstPage.height > 0 ? firstPage.height : 840.0;
      final double aspectRatio = pageHeight / pageWidth;

      int targetWidth = AppLimits.coverTargetWidthPx;
      int targetHeight = (targetWidth * aspectRatio).round().clamp(120, 720);
      if (targetHeight == 720 && aspectRatio > 0) {
        targetWidth = (targetHeight / aspectRatio).round().clamp(120, 720);
      }

      pdfImage = await firstPage.render(
        width: targetWidth,
        height: targetHeight,
        fullWidth: targetWidth.toDouble(),
        fullHeight: targetHeight.toDouble(),
        backgroundColor: 0xFFFFFFFF,
      );
      if (pdfImage == null) return null;

      uiImage = await pdfImage.createImage(
        pixelSizeThreshold: AppLimits.coverTargetWidthPx * 2,
      );
      final ByteData? byteData = await uiImage.toByteData(
        format: ui.ImageByteFormat.png,
      );
      return byteData?.buffer.asUint8List();
    } catch (_) {
      // Cover rendering is best-effort; fallback typographic cover handles null.
      return null;
    } finally {
      uiImage?.dispose();
      pdfImage?.dispose();
    }
  }
}

/// Orchestrates end-to-end local PDF import: validation, app-private vault copy,
/// `%PDF-` header check, page extraction, segmentation, cover save, and SQLite
/// persistence with guaranteed cleanup on any error.
class PdfImportService {
  PdfImportService({
    required FileVaultService fileVaultService,
    required PdfExtractor pdfExtractor,
    required TextSegmenter textSegmenter,
    required BookDao bookDao,
    required SegmentDao segmentDao,
    required ProgressDao progressDao,
    String Function()? idGenerator,
    DateTime Function()? clock,
  }) : _fileVaultService = fileVaultService,
       _pdfExtractor = pdfExtractor,
       _textSegmenter = textSegmenter,
       _bookDao = bookDao,
       _segmentDao = segmentDao,
       _progressDao = progressDao,
       _idGenerator = idGenerator ?? const Uuid().v4,
       _clock = clock ?? (() => DateTime.now().toUtc());

  final FileVaultService _fileVaultService;
  final PdfExtractor _pdfExtractor;
  final TextSegmenter _textSegmenter;
  final BookDao _bookDao;
  final SegmentDao _segmentDao;
  final ProgressDao _progressDao;
  final String Function() _idGenerator;
  final DateTime Function() _clock;

  static const List<int> _pdfMagicBytes = <int>[0x25, 0x50, 0x44, 0x46, 0x2D];
  static final RegExp _whitespacePattern = RegExp(r'\s+');
  static final RegExp _separatorPattern = RegExp(r'[_\-]+');
  static final RegExp _multiSpacePattern = RegExp(r' {2,}');

  /// Validates that [filePath] begins with (or contains within its first 1024
  /// bytes per PDF specification) the `%PDF-` header magic bytes.
  static Future<bool> hasPdfMagicHeader(String filePath) async {
    final File file = File(filePath);
    if (!await file.exists()) return false;

    final BytesBuilder builder = BytesBuilder(copy: false);
    await for (final List<int> chunk in file.openRead(0, 1024)) {
      builder.add(chunk);
      if (builder.length >= 1024) break;
    }
    final Uint8List header = builder.takeBytes();
    if (header.length < _pdfMagicBytes.length) return false;

    final int maxStart = header.length - _pdfMagicBytes.length;
    for (int i = 0; i <= maxStart; i++) {
      bool matched = true;
      for (int j = 0; j < _pdfMagicBytes.length; j++) {
        if (header[i + j] != _pdfMagicBytes[j]) {
          matched = false;
          break;
        }
      }
      if (matched) return true;
    }
    return false;
  }

  /// Derives a clean human-readable title from a PDF file name.
  static String deriveTitleFromFileName(String fileName) {
    final String baseName = p.basename(fileName.trim());
    String stripped = baseName;
    if (stripped.toLowerCase().endsWith('.pdf')) {
      stripped = stripped.substring(0, stripped.length - 4);
    }

    String cleaned = stripped
        .replaceAll(_separatorPattern, ' ')
        .replaceAll(_multiSpacePattern, ' ')
        .trim();

    if (cleaned.isEmpty) {
      return 'Dokumen Tanpa Judul';
    }

    // Apply clean title casing when the filename is entirely lowercase or
    // entirely uppercase; preserve natural author casing when mixed.
    final bool isAllLower = cleaned == cleaned.toLowerCase();
    final bool isAllUpper =
        cleaned == cleaned.toUpperCase() && cleaned != cleaned.toLowerCase();
    if (isAllLower || isAllUpper) {
      cleaned = cleaned
          .split(' ')
          .map((String word) {
            if (word.isEmpty) return word;
            final String lower = word.toLowerCase();
            return '${lower[0].toUpperCase()}${lower.substring(1)}';
          })
          .join(' ');
    }

    return cleaned;
  }

  /// Imports a single [PdfImportSource] into the local NARRA vault and database.
  Future<PdfImportResult> importPdfSource(
    PdfImportSource source, {
    PdfImportProgressCallback? onProgress,
    void Function(int fileSizeBytes)? onLargeFileWarning,
  }) async {
    final String? ext = source.resolvedExtension;
    if (ext != null && ext != 'pdf') {
      throw PdfImportException(
        'Format file .$ext tidak didukung. Hanya file PDF (.pdf) yang dapat diimpor.',
        reason: PdfImportErrorReason.unsupportedFormat,
      );
    }

    final int? knownSize = source.knownFileSize;
    if (knownSize != null && knownSize > AppLimits.pdfHardLimitBytes) {
      throw PdfImportException(
        'Ukuran file PDF melebihi batas maksimum ${AppLimits.pdfHardLimitMb} MB.',
        reason: PdfImportErrorReason.fileTooLarge,
      );
    }

    bool largeFileWarning = false;
    void maybeNotifyLargeFile(int bytes) {
      if (!largeFileWarning && bytes > AppLimits.pdfSoftWarningBytes) {
        largeFileWarning = true;
        onLargeFileWarning?.call(bytes);
      }
    }

    if (knownSize != null) {
      maybeNotifyLargeFile(knownSize);
    }

    final String bookId = _idGenerator();
    VaultedPdfFile? vaulted;
    String? coverPath;
    bool bookInserted = false;

    try {
      onProgress?.call(
        stage: 'Menyalin file PDF ke penyimpanan lokal...',
        currentPage: 0,
        totalPages: 0,
      );

      vaulted = await _copySourceToVault(bookId: bookId, source: source);
      maybeNotifyLargeFile(vaulted.fileSize);

      onProgress?.call(
        stage: 'Memvalidasi dokumen PDF...',
        currentPage: 0,
        totalPages: 0,
      );

      final bool validMagic = await hasPdfMagicHeader(vaulted.localPath);
      if (!validMagic) {
        throw const PdfImportException(
          'File yang dipilih bukan dokumen PDF yang valid (header %PDF- tidak ditemukan).',
          reason: PdfImportErrorReason.corrupted,
        );
      }

      onProgress?.call(
        stage: 'Membuka dokumen PDF...',
        currentPage: 0,
        totalPages: 0,
      );

      final ExtractedPdfResult extracted = await _pdfExtractor.extract(
        vaulted.localPath,
        onProgress: onProgress,
      );

      onProgress?.call(
        stage: 'Menyaring watermark & menyusun paragraf...',
        currentPage: extracted.pageCount,
        totalPages: extracted.pageCount,
      );

      final CleanedPagesResult cleaned = TextSegmenter.cleanPages(
        extracted.pages,
      );

      int totalNonWhitespaceChars = 0;
      for (final ExtractedPage page in cleaned.pages) {
        final int chars = page.rawText.replaceAll(_whitespacePattern, '').length;
        totalNonWhitespaceChars += chars;
      }

      final DateTime now = _clock().toUtc();
      final List<TextSegment> segments =
          totalNonWhitespaceChars < AppLimits.minExtractableTextChars
          ? const <TextSegment>[]
          : _textSegmenter.segmentPages(
              bookId: bookId,
              pages: cleaned.pages,
              createdAt: now,
              stripBoilerplate: false,
            );
      final bool isImageOnlyScan =
          totalNonWhitespaceChars < AppLimits.minExtractableTextChars ||
          segments.isEmpty;

      final Uint8List? coverBytes = extracted.coverPngBytes;
      if (coverBytes != null && coverBytes.isNotEmpty) {
        try {
          coverPath = await _fileVaultService.saveCoverPng(
            bookId: bookId,
            pngBytes: coverBytes,
          );
        } catch (_) {
          // Graceful fallback to typographic cover placeholder.
          coverPath = null;
        }
      }

      onProgress?.call(
        stage: 'Menyimpan ke koleksi...',
        currentPage: extracted.pageCount,
        totalPages: extracted.pageCount,
      );

      final String title = _resolveBookTitle(
        extractedTitle: extracted.title,
        fileName: source.fileName,
      );
      final String? author = _normalizeOptionalField(extracted.author);
      final List<TextSegment> persistedSegments = isImageOnlyScan
          ? const <TextSegment>[]
          : segments;

      final Book book = Book(
        id: bookId,
        title: title,
        author: author,
        sourceUri: source.sourceUri,
        localPath: vaulted.localPath,
        fileName: source.fileName,
        fileSize: vaulted.fileSize,
        pageCount: extracted.pageCount,
        segmentCount: persistedSegments.length,
        coverPath: coverPath,
        importStatus: BookImportStatus.ready,
        isScannedPdf: isImageOnlyScan,
        ocrCompletedPages: isImageOnlyScan ? 0 : extracted.pageCount,
        createdAt: now,
        updatedAt: now,
      );

      await _bookDao.insertBook(book);
      bookInserted = true;

      if (persistedSegments.isNotEmpty) {
        await _segmentDao.insertSegmentsBatch(persistedSegments);
      }

      final int firstPage = isImageOnlyScan
          ? 1
          : (persistedSegments.first.pageNumber ?? 1);
      final ReadingProgress initialProgress = ReadingProgress(
        id: _idGenerator(),
        bookId: bookId,
        currentPage: firstPage,
        currentSegmentId: isImageOnlyScan ? null : persistedSegments.first.id,
        currentSegmentIndex: 0,
        progressPercent: 0.0,
        lastOpenedAt: now,
        updatedAt: now,
      );
      await _progressDao.upsertProgress(initialProgress);

      return PdfImportResult(
        book: book,
        segments: persistedSegments,
        initialProgress: initialProgress,
        largeFileWarning: largeFileWarning,
        isImageOnlyScan: isImageOnlyScan,
        removedRepeatedWatermark: cleaned.removedRepeatedWatermark,
      );
    } on AppException {
      await _cleanupFailedImport(
        bookId: bookId,
        bookInserted: bookInserted,
        localPath: vaulted?.localPath,
        coverPath: coverPath,
      );
      rethrow;
    } catch (e, st) {
      await _cleanupFailedImport(
        bookId: bookId,
        bookInserted: bookInserted,
        localPath: vaulted?.localPath,
        coverPath: coverPath,
      );
      throw PdfImportException(
        'Gagal mengimpor file PDF.',
        reason: PdfImportErrorReason.extractionFailed,
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<VaultedPdfFile> _copySourceToVault({
    required String bookId,
    required PdfImportSource source,
  }) async {
    final String? localPath = source.localSourcePath;
    final Stream<List<int>> Function()? streamOpener = source.openByteStream;

    if (localPath != null && localPath.trim().isNotEmpty) {
      final bool exists = await File(localPath).exists();
      if (exists || streamOpener == null) {
        return _fileVaultService.importPdfFromFile(
          bookId: bookId,
          sourceFilePath: localPath,
        );
      }
    }

    if (streamOpener != null) {
      return _fileVaultService.importPdfFromStream(
        bookId: bookId,
        byteStream: streamOpener(),
      );
    }

    throw const PdfImportException(
      'File PDF yang dipilih tidak dapat diakses.',
      reason: PdfImportErrorReason.fileNotFound,
    );
  }

  Future<void> _cleanupFailedImport({
    required String bookId,
    required bool bookInserted,
    String? localPath,
    String? coverPath,
  }) async {
    if (bookInserted) {
      try {
        await _bookDao.deleteBook(bookId);
      } catch (_) {}
    }
    try {
      await _fileVaultService.deleteBookFiles(
        bookId: bookId,
        localPath: localPath,
        coverPath: coverPath,
      );
    } catch (_) {}
  }

  String _resolveBookTitle({
    required String? extractedTitle,
    required String fileName,
  }) {
    final String? normalized = _normalizeOptionalField(extractedTitle);
    if (normalized != null && normalized.toLowerCase() != 'untitled') {
      return normalized;
    }
    return deriveTitleFromFileName(fileName);
  }

  String? _normalizeOptionalField(String? value) {
    final String trimmed = (value ?? '').trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

final Provider<PdfExtractor> pdfExtractorProvider = Provider<PdfExtractor>((
  ref,
) {
  return const PdfrxPdfExtractor();
});

final Provider<PdfFilePicker> pdfFilePickerProvider = Provider<PdfFilePicker>((
  ref,
) {
  return const DevicePdfFilePicker();
});

final Provider<TextSegmenter> textSegmenterProvider = Provider<TextSegmenter>((
  ref,
) {
  return TextSegmenter();
});

final Provider<PdfImportService> pdfImportServiceProvider =
    Provider<PdfImportService>((ref) {
      return PdfImportService(
        fileVaultService: ref.watch(fileVaultServiceProvider),
        pdfExtractor: ref.watch(pdfExtractorProvider),
        textSegmenter: ref.watch(textSegmenterProvider),
        bookDao: ref.watch(bookDaoProvider),
        segmentDao: ref.watch(segmentDaoProvider),
        progressDao: ref.watch(progressDaoProvider),
      );
    });
