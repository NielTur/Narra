const Object _sentinel = Object();

/// Immutable user bookmark tied to a specific book and text segment.
class Bookmark {
  const Bookmark({
    required this.id,
    required this.bookId,
    required this.segmentId,
    required this.pageNumber,
    this.label,
    this.excerpt,
    required this.createdAt,
  });

  final String id;
  final String bookId;
  final String segmentId;
  final int pageNumber;
  final String? label;
  final String? excerpt;
  final DateTime createdAt;

  Bookmark copyWith({
    String? id,
    String? bookId,
    String? segmentId,
    int? pageNumber,
    Object? label = _sentinel,
    Object? excerpt = _sentinel,
    DateTime? createdAt,
  }) {
    return Bookmark(
      id: id ?? this.id,
      bookId: bookId ?? this.bookId,
      segmentId: segmentId ?? this.segmentId,
      pageNumber: pageNumber ?? this.pageNumber,
      label: identical(label, _sentinel) ? this.label : label as String?,
      excerpt: identical(excerpt, _sentinel)
          ? this.excerpt
          : excerpt as String?,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Bookmark &&
        other.id == id &&
        other.bookId == bookId &&
        other.segmentId == segmentId &&
        other.pageNumber == pageNumber &&
        other.label == label &&
        other.excerpt == excerpt &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    bookId,
    segmentId,
    pageNumber,
    label,
    excerpt,
    createdAt,
  );

  @override
  String toString() =>
      'Bookmark(id: $id, bookId: $bookId, segmentId: $segmentId, page: $pageNumber)';
}
