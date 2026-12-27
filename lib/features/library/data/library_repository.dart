import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/progress_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/data/pdf_import_service.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';

/// Repository coordinating local library book queries, PDF import, and safe
/// removal from NARRA's app-private vault & SQLite database.
class LibraryRepository {
  const LibraryRepository({
    required BookDao bookDao,
    required ProgressDao progressDao,
    required FileVaultService fileVaultService,
    required PdfImportService pdfImportService,
    required PdfFilePicker pdfFilePicker,
  }) : _bookDao = bookDao,
       _progressDao = progressDao,
       _fileVaultService = fileVaultService,
       _pdfImportService = pdfImportService,
       _pdfFilePicker = pdfFilePicker;

  final BookDao _bookDao;
  final ProgressDao _progressDao;
  final FileVaultService _fileVaultService;
  final PdfImportService _pdfImportService;
  final PdfFilePicker _pdfFilePicker;

  /// Loads library books paired with their latest reading progress.
  /// When [searchQuery] is provided, filters case-insensitively by title/author.
  Future<List<BookWithProgress>> getAllBooksWithProgress({
    String? searchQuery,
  }) async {
    final String trimmed = (searchQuery ?? '').trim();
    final List<Book> books = trimmed.isEmpty
        ? await _bookDao.getAllBooks()
        : await _bookDao.searchBooks(trimmed);
    final Map<String, ReadingProgress> progressMap = await _progressDao
        .getAllProgressByBookId();

    return books
        .map(
          (Book book) =>
              BookWithProgress(book: book, progress: progressMap[book.id]),
        )
        .toList(growable: false);
  }

  /// Loads a single book paired with its reading progress, or `null` if absent.
  Future<BookWithProgress?> getBookWithProgress(String bookId) async {
    final Book? book = await _bookDao.getBookById(bookId);
    if (book == null) return null;
    final ReadingProgress? progress = await _progressDao.getProgressForBook(
      bookId,
    );
    return BookWithProgress(book: book, progress: progress);
  }

  /// Returns the most recently opened book for Home's Continue Reading card.
  Future<BookWithProgress?> getContinueReadingBook() async {
    final ReadingProgress? recentProgress = await _progressDao
        .getMostRecentlyOpened();
    if (recentProgress != null) {
      final Book? book = await _bookDao.getBookById(recentProgress.bookId);
      if (book != null) {
        return BookWithProgress(book: book, progress: recentProgress);
      }
    }

    final List<Book> recentBooks = await _bookDao.getRecentlyAdded(limit: 1);
    if (recentBooks.isEmpty) return null;
    final Book fallbackBook = recentBooks.first;
    final ReadingProgress? progress = await _progressDao.getProgressForBook(
      fallbackBook.id,
    );
    return BookWithProgress(book: fallbackBook, progress: progress);
  }

  /// Returns recently imported books paired with their reading progress.
  Future<List<BookWithProgress>> getRecentlyAddedBooks({int limit = 10}) async {
    final List<Book> books = await _bookDao.getRecentlyAdded(limit: limit);
    final Map<String, ReadingProgress> progressMap = await _progressDao
        .getAllProgressByBookId();
    return books
        .map(
          (Book book) =>
              BookWithProgress(book: book, progress: progressMap[book.id]),
        )
        .toList(growable: false);
  }

  /// Opens the platform PDF file picker and returns the selected source,
  /// or `null` if the user cancelled.
  Future<PdfImportSource?> pickPdfSource() => _pdfFilePicker.pickPdf();

  /// Imports a previously selected [PdfImportSource].
  Future<PdfImportResult> importPdfSource(
    PdfImportSource source, {
    PdfImportProgressCallback? onProgress,
    void Function(int fileSizeBytes)? onLargeFileWarning,
  }) {
    return _pdfImportService.importPdfSource(
      source,
      onProgress: onProgress,
      onLargeFileWarning: onLargeFileWarning,
    );
  }

  /// Convenience method that opens the platform picker and imports the chosen PDF.
  Future<PdfImportResult?> pickAndImportPdf({
    PdfImportProgressCallback? onProgress,
    void Function(int fileSizeBytes)? onLargeFileWarning,
  }) async {
    final PdfImportSource? source = await pickPdfSource();
    if (source == null) return null;
    return importPdfSource(
      source,
      onProgress: onProgress,
      onLargeFileWarning: onLargeFileWarning,
    );
  }

  /// Removes a book from NARRA's SQLite database (with cascade deletion of
  /// progress, segments, narration metadata, and bookmarks) and deletes ONLY
  /// NARRA's app-private vault copy and cover thumbnail.
  ///
  /// The user's original external PDF file is NEVER touched or deleted.
  Future<void> deleteBook(String bookId) async {
    final Book? existing = await _bookDao.getBookById(bookId);
    await _bookDao.deleteBook(bookId);
    await _fileVaultService.deleteBookFiles(
      bookId: bookId,
      localPath: existing?.localPath,
      coverPath: existing?.coverPath,
    );
  }
}

final Provider<LibraryRepository> libraryRepositoryProvider =
    Provider<LibraryRepository>((ref) {
      return LibraryRepository(
        bookDao: ref.watch(bookDaoProvider),
        progressDao: ref.watch(progressDaoProvider),
        fileVaultService: ref.watch(fileVaultServiceProvider),
        pdfImportService: ref.watch(pdfImportServiceProvider),
        pdfFilePicker: ref.watch(pdfFilePickerProvider),
      );
    });
