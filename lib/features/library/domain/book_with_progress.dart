import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';

const Object _sentinel = Object();

/// Immutable composite combining a [Book] with its optional [ReadingProgress].
class BookWithProgress {
  const BookWithProgress({
    required this.book,
    this.progress,
  });

  final Book book;
  final ReadingProgress? progress;

  /// Normalized reading progress fraction in `[0.0, 1.0]`.
  double get progressPercent =>
      (progress?.progressPercent ?? 0.0).clamp(0.0, 1.0).toDouble();

  /// Rounded integer percentage `[0, 100]` for UI labels.
  int get progressPercentageInt => (progressPercent * 100).round();

  /// One-based current page number (falls back to page 1 when pages exist).
  int get currentPage {
    final int? savedPage = progress?.currentPage;
    if (savedPage != null && savedPage > 0) {
      return book.pageCount > 0
          ? savedPage.clamp(1, book.pageCount)
          : savedPage;
    }
    return book.pageCount > 0 ? 1 : 0;
  }

  /// Most recent user activity timestamp for sorting Continue Reading candidates.
  DateTime get lastActivityAt => progress?.lastOpenedAt ?? book.createdAt;

  bool get hasStartedReading => progressPercent > 0.0;

  bool get isCompleted => progressPercent >= 0.999;

  /// True when the imported PDF has no extractable text segments (image-only
  /// scan) and should be read in PDF Page Mode without TTS narration.
  bool get isImageOnlyScan => book.segmentCount == 0;

  bool get isScannedPdf => book.isScannedPdf;
  int get ocrCompletedPages => book.ocrCompletedPages;
  bool get isEffectiveScan => book.isEffectiveScan;
  int get ocrProgressPercent => book.ocrProgressPercent;
  bool get isOcrNotStarted => book.isOcrNotStarted;
  bool get isOcrPartial => book.isOcrPartial;
  bool get isOcrComplete => book.isOcrComplete;
  bool get canResumeOcr => book.canResumeOcr;

  BookWithProgress copyWith({
    Book? book,
    Object? progress = _sentinel,
  }) {
    return BookWithProgress(
      book: book ?? this.book,
      progress: identical(progress, _sentinel)
          ? this.progress
          : progress as ReadingProgress?,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is BookWithProgress &&
        other.book == book &&
        other.progress == progress;
  }

  @override
  int get hashCode => Object.hash(book, progress);

  @override
  String toString() =>
      'BookWithProgress(book: ${book.id}, progress: $progressPercentageInt%)';
}
