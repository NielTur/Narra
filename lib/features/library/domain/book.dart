const Object _sentinel = Object();

/// Processing lifecycle of an imported PDF book (PRD Section 8.1).
enum BookImportStatus {
  pending('pending'),
  ready('ready'),
  failed('failed');

  const BookImportStatus(this.storageValue);

  final String storageValue;

  static BookImportStatus fromStorageValue(String? value) {
    final String normalized = (value ?? '').trim().toLowerCase();
    for (final BookImportStatus status in BookImportStatus.values) {
      if (status.storageValue == normalized) {
        return status;
      }
    }
    return BookImportStatus.pending;
  }
}

/// Immutable book metadata entity stored in the `books` table.
class Book {
  const Book({
    required this.id,
    required this.title,
    this.author,
    required this.sourceUri,
    required this.localPath,
    required this.fileName,
    required this.fileSize,
    required this.pageCount,
    this.segmentCount = 0,
    this.coverPath,
    required this.importStatus,
    this.errorMessage,
    this.isScannedPdf = false,
    this.ocrCompletedPages = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final String? author;
  final String sourceUri;
  final String localPath;
  final String fileName;
  final int fileSize;
  final int pageCount;
  final int segmentCount;
  final String? coverPath;
  final BookImportStatus importStatus;
  final String? errorMessage;
  final bool isScannedPdf;
  final int ocrCompletedPages;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isReady => importStatus == BookImportStatus.ready;
  bool get isFailed => importStatus == BookImportStatus.failed;
  bool get isPending => importStatus == BookImportStatus.pending;

  bool get isEffectiveScan => isScannedPdf || segmentCount == 0;

  int get ocrProgressPercent {
    if (pageCount <= 0) return 0;
    final int completed = ocrCompletedPages.clamp(0, pageCount);
    return ((completed / pageCount) * 100).round().clamp(0, 100);
  }

  bool get isOcrNotStarted => isEffectiveScan && ocrCompletedPages == 0;

  bool get isOcrPartial =>
      isEffectiveScan &&
      ocrCompletedPages > 0 &&
      pageCount > 0 &&
      ocrCompletedPages < pageCount;

  bool get isOcrComplete =>
      isScannedPdf && pageCount > 0 && ocrCompletedPages >= pageCount;

  bool get canResumeOcr =>
      isEffectiveScan &&
      (pageCount > 0 ? ocrCompletedPages < pageCount : segmentCount == 0);

  Book copyWith({
    String? id,
    String? title,
    Object? author = _sentinel,
    String? sourceUri,
    String? localPath,
    String? fileName,
    int? fileSize,
    int? pageCount,
    int? segmentCount,
    Object? coverPath = _sentinel,
    BookImportStatus? importStatus,
    Object? errorMessage = _sentinel,
    bool? isScannedPdf,
    int? ocrCompletedPages,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Book(
      id: id ?? this.id,
      title: title ?? this.title,
      author: identical(author, _sentinel) ? this.author : author as String?,
      sourceUri: sourceUri ?? this.sourceUri,
      localPath: localPath ?? this.localPath,
      fileName: fileName ?? this.fileName,
      fileSize: fileSize ?? this.fileSize,
      pageCount: pageCount ?? this.pageCount,
      segmentCount: segmentCount ?? this.segmentCount,
      coverPath: identical(coverPath, _sentinel)
          ? this.coverPath
          : coverPath as String?,
      importStatus: importStatus ?? this.importStatus,
      errorMessage: identical(errorMessage, _sentinel)
          ? this.errorMessage
          : errorMessage as String?,
      isScannedPdf: isScannedPdf ?? this.isScannedPdf,
      ocrCompletedPages: ocrCompletedPages ?? this.ocrCompletedPages,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Book &&
        other.id == id &&
        other.title == title &&
        other.author == author &&
        other.sourceUri == sourceUri &&
        other.localPath == localPath &&
        other.fileName == fileName &&
        other.fileSize == fileSize &&
        other.pageCount == pageCount &&
        other.segmentCount == segmentCount &&
        other.coverPath == coverPath &&
        other.importStatus == importStatus &&
        other.errorMessage == errorMessage &&
        other.isScannedPdf == isScannedPdf &&
        other.ocrCompletedPages == ocrCompletedPages &&
        other.createdAt == createdAt &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    title,
    author,
    sourceUri,
    localPath,
    fileName,
    fileSize,
    pageCount,
    segmentCount,
    coverPath,
    importStatus,
    errorMessage,
    isScannedPdf,
    ocrCompletedPages,
    createdAt,
    updatedAt,
  );

  @override
  String toString() =>
      'Book(id: $id, title: $title, status: ${importStatus.storageValue}, pages: $pageCount, segments: $segmentCount, isScannedPdf: $isScannedPdf, ocrCompletedPages: $ocrCompletedPages)';
}
