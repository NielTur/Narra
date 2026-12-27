const Object _sentinel = Object();

/// Semantic role of an extracted text segment within a book page.
enum SegmentType {
  body('body'),
  footnote('footnote');

  const SegmentType(this.dbValue);

  final String dbValue;

  static SegmentType fromDbValue(String? value) {
    final String normalized = (value ?? '').trim().toLowerCase();
    for (final SegmentType type in SegmentType.values) {
      if (type.dbValue == normalized) {
        return type;
      }
    }
    return SegmentType.body;
  }
}

/// Immutable extracted reading/narration unit stored in `text_segments`.
class TextSegment {
  const TextSegment({
    required this.id,
    required this.bookId,
    required this.sequenceNo,
    this.pageNumber,
    required this.paragraphIndex,
    required this.content,
    required this.charCount,
    this.startOffset,
    this.endOffset,
    this.segmentType = SegmentType.body,
    required this.createdAt,
  });

  final String id;
  final String bookId;

  /// Zero-based sequential order within the book.
  final int sequenceNo;

  /// One-based source PDF page number, if available.
  final int? pageNumber;

  /// Zero-based paragraph index on the source page (or book).
  final int paragraphIndex;

  final String content;
  final int charCount;
  final int? startOffset;
  final int? endOffset;
  final SegmentType segmentType;
  final DateTime createdAt;

  bool get isFootnote => segmentType == SegmentType.footnote;

  TextSegment copyWith({
    String? id,
    String? bookId,
    int? sequenceNo,
    Object? pageNumber = _sentinel,
    int? paragraphIndex,
    String? content,
    int? charCount,
    Object? startOffset = _sentinel,
    Object? endOffset = _sentinel,
    SegmentType? segmentType,
    DateTime? createdAt,
  }) {
    final String nextContent = content ?? this.content;
    return TextSegment(
      id: id ?? this.id,
      bookId: bookId ?? this.bookId,
      sequenceNo: sequenceNo ?? this.sequenceNo,
      pageNumber: identical(pageNumber, _sentinel)
          ? this.pageNumber
          : pageNumber as int?,
      paragraphIndex: paragraphIndex ?? this.paragraphIndex,
      content: nextContent,
      charCount: charCount ?? (content != null ? nextContent.length : this.charCount),
      startOffset: identical(startOffset, _sentinel)
          ? this.startOffset
          : startOffset as int?,
      endOffset: identical(endOffset, _sentinel)
          ? this.endOffset
          : endOffset as int?,
      segmentType: segmentType ?? this.segmentType,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TextSegment &&
        other.id == id &&
        other.bookId == bookId &&
        other.sequenceNo == sequenceNo &&
        other.pageNumber == pageNumber &&
        other.paragraphIndex == paragraphIndex &&
        other.content == content &&
        other.charCount == charCount &&
        other.startOffset == startOffset &&
        other.endOffset == endOffset &&
        other.segmentType == segmentType &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    bookId,
    sequenceNo,
    pageNumber,
    paragraphIndex,
    content,
    charCount,
    startOffset,
    endOffset,
    segmentType,
    createdAt,
  );

  @override
  String toString() =>
      'TextSegment(id: $id, seq: $sequenceNo, page: $pageNumber, type: ${segmentType.dbValue}, chars: $charCount)';
}
