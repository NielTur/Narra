const Object _sentinel = Object();

/// Immutable reading progress record stored in `reading_progress` (1:0..1 with `books`).
class ReadingProgress {
  const ReadingProgress({
    required this.id,
    required this.bookId,
    required this.currentPage,
    this.currentSegmentId,
    this.currentSegmentIndex = 0,
    required this.progressPercent,
    required this.lastOpenedAt,
    required this.updatedAt,
  });

  final String id;
  final String bookId;

  /// One-based current page number.
  final int currentPage;

  final String? currentSegmentId;

  /// Zero-based current segment index within the book's ordered segments.
  final int currentSegmentIndex;

  /// Normalized progress fraction in the range `[0.0, 1.0]`.
  final double progressPercent;

  final DateTime lastOpenedAt;
  final DateTime updatedAt;

  /// Rounded percentage `[0, 100]` for UI labels.
  int get progressPercentageInt =>
      (progressPercent.clamp(0.0, 1.0) * 100).round();

  ReadingProgress copyWith({
    String? id,
    String? bookId,
    int? currentPage,
    Object? currentSegmentId = _sentinel,
    int? currentSegmentIndex,
    double? progressPercent,
    DateTime? lastOpenedAt,
    DateTime? updatedAt,
  }) {
    return ReadingProgress(
      id: id ?? this.id,
      bookId: bookId ?? this.bookId,
      currentPage: currentPage ?? this.currentPage,
      currentSegmentId: identical(currentSegmentId, _sentinel)
          ? this.currentSegmentId
          : currentSegmentId as String?,
      currentSegmentIndex: currentSegmentIndex ?? this.currentSegmentIndex,
      progressPercent: progressPercent ?? this.progressPercent,
      lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ReadingProgress &&
        other.id == id &&
        other.bookId == bookId &&
        other.currentPage == currentPage &&
        other.currentSegmentId == currentSegmentId &&
        other.currentSegmentIndex == currentSegmentIndex &&
        other.progressPercent == progressPercent &&
        other.lastOpenedAt == lastOpenedAt &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    bookId,
    currentPage,
    currentSegmentId,
    currentSegmentIndex,
    progressPercent,
    lastOpenedAt,
    updatedAt,
  );

  @override
  String toString() =>
      'ReadingProgress(bookId: $bookId, page: $currentPage, segmentIdx: $currentSegmentIndex, progress: $progressPercentageInt%)';
}
