import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/features/library/data/library_repository.dart';
import 'package:narra/features/library/data/pdf_import_service.dart';
import 'package:narra/features/library/data/pdf_ocr_service.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';
import 'package:narra/features/library/presentation/ocr_job_controller.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';

/// Immutable live progress model displayed while importing a PDF document.
class PdfImportProgress {
  const PdfImportProgress({
    required this.fileName,
    required this.stage,
    this.currentPage = 0,
    this.totalPages = 0,
  });

  final String fileName;
  final String stage;
  final int currentPage;
  final int totalPages;

  /// Determinate fraction `[0.0, 1.0]` when [totalPages] is known, otherwise `null`.
  double? get fraction => totalPages > 0
      ? (currentPage / totalPages).clamp(0.0, 1.0).toDouble()
      : null;

  PdfImportProgress copyWith({
    String? fileName,
    String? stage,
    int? currentPage,
    int? totalPages,
  }) {
    return PdfImportProgress(
      fileName: fileName ?? this.fileName,
      stage: stage ?? this.stage,
      currentPage: currentPage ?? this.currentPage,
      totalPages: totalPages ?? this.totalPages,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PdfImportProgress &&
        other.fileName == fileName &&
        other.stage == stage &&
        other.currentPage == currentPage &&
        other.totalPages == totalPages;
  }

  @override
  int get hashCode => Object.hash(fileName, stage, currentPage, totalPages);
}

/// Display layout preference for the Library collection view.
enum LibraryViewMode { list, grid }

/// Active non-blocking PDF import progress, or `null` when idle.
final StateProvider<PdfImportProgress?> importProgressProvider =
    StateProvider<PdfImportProgress?>((ref) => null);

/// Live search query filtering the Library screen by title or author.
final StateProvider<String> librarySearchQueryProvider = StateProvider<String>(
  (ref) => '',
);

/// Current Library layout preference (list or grid).
final StateProvider<LibraryViewMode> libraryViewModeProvider =
    StateProvider<LibraryViewMode>((ref) => LibraryViewMode.list);

/// Optional soft warning emitted during import (e.g. file > 50 MB).
final StateProvider<String?> libraryImportWarningProvider =
    StateProvider<String?>((ref) => null);

/// Most recent completed [PdfImportResult] (used by UI flows to surface scan
/// or watermark filtering notices).
final StateProvider<PdfImportResult?> lastImportResultProvider =
    StateProvider<PdfImportResult?>((ref) => null);

/// Main controller powering Home and Library book collections.
final AsyncNotifierProvider<LibraryController, List<BookWithProgress>>
libraryControllerProvider =
    AsyncNotifierProvider<LibraryController, List<BookWithProgress>>(
      LibraryController.new,
    );

class LibraryController extends AsyncNotifier<List<BookWithProgress>> {
  @override
  Future<List<BookWithProgress>> build() async {
    // Automatically refresh Home & Library whenever reading progress updates.
    ref.watch(progressRevisionProvider);
    final LibraryRepository repository = ref.watch(libraryRepositoryProvider);
    return repository.getAllBooksWithProgress();
  }

  /// Explicitly reloads all books and progress from SQLite.
  Future<void> refresh() async {
    final LibraryRepository repository = ref.read(libraryRepositoryProvider);
    state = await AsyncValue.guard(repository.getAllBooksWithProgress);
  }

  /// Prompts the user to pick a PDF file, imports it locally with live progress
  /// updates, and refreshes the library collection.
  ///
  /// Returns the newly imported [Book], or `null` if the user cancelled or an
  /// import is already in progress.
  Future<Book?> importPdf() async {
    final PdfImportResult? result = await importPdfWithDetails();
    return result?.book;
  }

  /// Same as [importPdf], returning full [PdfImportResult] metadata including
  /// `isImageOnlyScan` and `removedRepeatedWatermark` flags.
  Future<PdfImportResult?> importPdfWithDetails() async {
    if (ref.read(importProgressProvider) != null) {
      return null;
    }

    final LibraryRepository repository = ref.read(libraryRepositoryProvider);
    ref.read(libraryImportWarningProvider.notifier).state = null;
    ref.read(lastImportResultProvider.notifier).state = null;

    final PdfImportSource? picked = await repository.pickPdfSource();
    if (picked == null) {
      return null;
    }

    ref.read(importProgressProvider.notifier).state = PdfImportProgress(
      fileName: picked.fileName,
      stage: 'Menyiapkan impor...',
    );

    try {
      final PdfImportResult result = await repository.importPdfSource(
        picked,
        onProgress: ({
          required String stage,
          required int currentPage,
          required int totalPages,
        }) {
          ref.read(importProgressProvider.notifier).state = PdfImportProgress(
            fileName: picked.fileName,
            stage: stage,
            currentPage: currentPage,
            totalPages: totalPages,
          );
        },
        onLargeFileWarning: (int fileSizeBytes) {
          final double sizeMb = fileSizeBytes / AppLimits.bytesPerMegabyte;
          ref.read(libraryImportWarningProvider.notifier).state =
              'Ukuran PDF cukup besar (${sizeMb.toStringAsFixed(1)} MB). Ekstraksi teks mungkin memerlukan waktu sedikit lebih lama.';
        },
      );

      final List<BookWithProgress> updatedBooks = await repository
          .getAllBooksWithProgress();
      state = AsyncData<List<BookWithProgress>>(updatedBooks);
      ref.read(lastImportResultProvider.notifier).state = result;
      return result;
    } finally {
      ref.read(importProgressProvider.notifier).state = null;
    }
  }

  /// Runs 100% offline on-device OCR for [bookId] via [ocrJobControllerProvider].
  Future<PdfOcrResult?> runOcrForBook(
    String bookId, {
    PdfOcrCancellationToken? cancelToken,
  }) {
    return ref
        .read(ocrJobControllerProvider.notifier)
        .startOrResumeOcr(bookId, cancelToken: cancelToken);
  }

  /// Cancels any active OCR job for [bookId], stops active narration if loaded,
  /// deletes the book from SQLite (with cascade), and cleans up NARRA's
  /// app-private vault copy & cover.
  ///
  /// The user's original external PDF file is never deleted.
  Future<void> deleteBook(String bookId) async {
    await ref
        .read(ocrJobControllerProvider.notifier)
        .cancelIfRunningForBook(bookId);
    await ref.read(narrationControllerProvider.notifier).onBookDeleted(bookId);
    final LibraryRepository repository = ref.read(libraryRepositoryProvider);
    await repository.deleteBook(bookId);
    final List<BookWithProgress> updatedBooks = await repository
        .getAllBooksWithProgress();
    state = AsyncData<List<BookWithProgress>>(updatedBooks);
  }

  /// Case-insensitive in-memory filter matching book title or author.
  static List<BookWithProgress> filterBooks(
    List<BookWithProgress> books,
    String query,
  ) {
    final String normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return books;
    return books
        .where((BookWithProgress item) {
          final bool titleMatch = item.book.title.toLowerCase().contains(
            normalized,
          );
          final bool authorMatch = (item.book.author ?? '')
              .toLowerCase()
              .contains(normalized);
          return titleMatch || authorMatch;
        })
        .toList(growable: false);
  }

  /// Selects the most recently opened book for Home's Continue Reading card.
  static BookWithProgress? pickContinueReading(List<BookWithProgress> books) {
    if (books.isEmpty) return null;
    BookWithProgress best = books.first;
    for (int i = 1; i < books.length; i++) {
      final BookWithProgress candidate = books[i];
      if (candidate.lastActivityAt.isAfter(best.lastActivityAt)) {
        best = candidate;
      }
    }
    return best;
  }
}
