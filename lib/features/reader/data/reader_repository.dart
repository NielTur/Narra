import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/bookmark_dao.dart';
import 'package:narra/database/daos/progress_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:narra/features/reader/data/chapter_detector.dart';
import 'package:narra/features/reader/domain/bookmark.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:uuid/uuid.dart';

export 'package:narra/features/reader/data/chapter_detector.dart';

/// Aggregated immutable bundle loaded when opening a book in the Reader.
class ReaderBookData {
  const ReaderBookData({
    required this.book,
    required this.segments,
    required this.progress,
    required this.bookmarks,
    required this.chapters,
  });

  final Book book;
  final List<TextSegment> segments;
  final ReadingProgress? progress;
  final List<Bookmark> bookmarks;
  final List<ChapterEntry> chapters;
}

/// Repository coordinating Reader data reads, reading progress persistence,
/// bookmark CRUD, and heuristic chapter detection.
class ReaderRepository {
  ReaderRepository({
    required BookDao bookDao,
    required SegmentDao segmentDao,
    required ProgressDao progressDao,
    required BookmarkDao bookmarkDao,
    void Function()? onProgressSaved,
    String Function()? idGenerator,
    DateTime Function()? clock,
  }) : _bookDao = bookDao,
       _segmentDao = segmentDao,
       _progressDao = progressDao,
       _bookmarkDao = bookmarkDao,
       _onProgressSaved = onProgressSaved,
       _idGenerator = idGenerator ?? _defaultIdGenerator,
       _clock = clock ?? _defaultClock;

  static const Uuid _uuid = Uuid();
  static String _defaultIdGenerator() => _uuid.v4();
  static DateTime _defaultClock() => DateTime.now().toUtc();

  final BookDao _bookDao;
  final SegmentDao _segmentDao;
  final ProgressDao _progressDao;
  final BookmarkDao _bookmarkDao;
  final void Function()? _onProgressSaved;
  final String Function() _idGenerator;
  final DateTime Function() _clock;

  /// Loads book metadata, ordered segments, last progress, bookmarks, and
  /// heuristically detected chapter/section headings. Returns `null` if the
  /// book does not exist in local SQLite.
  Future<ReaderBookData?> loadBookData(String bookId) async {
    final Book? book = await _bookDao.getBookById(bookId);
    if (book == null) {
      return null;
    }

    final List<TextSegment> segments = await _segmentDao.getSegmentsForBook(
      bookId,
    );
    final ReadingProgress? progress = await _progressDao.getProgressForBook(
      bookId,
    );
    final List<Bookmark> bookmarks = await _bookmarkDao.getBookmarksForBook(
      bookId,
    );
    final List<ChapterEntry> chapters = ChapterDetector.detect(segments);

    return ReaderBookData(
      book: book,
      segments: segments,
      progress: progress,
      bookmarks: bookmarks,
      chapters: chapters,
    );
  }

  /// Persists the reader's current reading position to `reading_progress`
  /// (including updating `last_opened_at`) and notifies listeners via
  /// `progressRevisionProvider`.
  ///
  /// For image-only scan PDFs (`segments.isEmpty`), computes page-based
  /// `progressPercent = (currentPage / pageCount).clamp(0.0, 1.0)`.
  Future<ReadingProgress> saveProgress({
    required String bookId,
    required int segmentIndex,
    required List<TextSegment> segments,
    int? pageNumberOverride,
    int? totalPages,
    DateTime? openedAt,
  }) async {
    final DateTime now = (openedAt ?? _clock()).toUtc();
    final ReadingProgress? existing = await _progressDao.getProgressForBook(
      bookId,
    );

    final int safeIndex = segments.isEmpty
        ? 0
        : segmentIndex.clamp(0, segments.length - 1);
    final TextSegment? activeSegment =
        segments.isEmpty ? null : segments[safeIndex];

    final int resolvedPage =
        (pageNumberOverride ?? activeSegment?.pageNumber ?? 1).clamp(1, 999999);

    final double progressPercent;
    if (segments.isEmpty) {
      final int? resolvedTotalPages =
          totalPages ?? (await _bookDao.getBookById(bookId))?.pageCount;
      if (resolvedTotalPages != null && resolvedTotalPages > 0) {
        progressPercent = (resolvedPage / resolvedTotalPages)
            .clamp(0.0, 1.0)
            .toDouble();
      } else {
        progressPercent = 0.0;
      }
    } else if (segments.length == 1) {
      progressPercent = 1.0;
    } else {
      progressPercent = (safeIndex / (segments.length - 1)).clamp(0.0, 1.0);
    }

    final ReadingProgress nextProgress = ReadingProgress(
      id: existing?.id ?? _idGenerator(),
      bookId: bookId,
      currentPage: resolvedPage,
      currentSegmentId: activeSegment?.id,
      currentSegmentIndex: safeIndex,
      progressPercent: progressPercent,
      lastOpenedAt: now,
      updatedAt: now,
    );

    await _progressDao.upsertProgress(nextProgress);
    _onProgressSaved?.call();
    return nextProgress;
  }

  /// Loads all bookmarks for [bookId], newest first.
  Future<List<Bookmark>> getBookmarks(String bookId) {
    return _bookmarkDao.getBookmarksForBook(bookId);
  }

  /// Adds a bookmark for [segment]. If a bookmark already exists for the same
  /// segment, updates its label (if provided) or returns the existing entry.
  Future<Bookmark> addBookmark({
    required String bookId,
    required TextSegment segment,
    String? label,
  }) async {
    final String? cleanedLabel = _cleanOptionalLabel(label);
    final Bookmark? existing = await _bookmarkDao.getBookmarkForSegment(
      segment.id,
    );

    if (existing != null) {
      if (cleanedLabel == null || cleanedLabel == existing.label) {
        return existing;
      }
      final Bookmark updated = existing.copyWith(label: cleanedLabel);
      await _bookmarkDao.insertBookmark(updated);
      return updated;
    }

    final Bookmark bookmark = Bookmark(
      id: _idGenerator(),
      bookId: bookId,
      segmentId: segment.id,
      pageNumber: (segment.pageNumber ?? 1).clamp(1, 999999),
      label: cleanedLabel,
      excerpt: buildExcerpt(segment.content),
      createdAt: _clock().toUtc(),
    );

    await _bookmarkDao.insertBookmark(bookmark);
    return bookmark;
  }

  /// Toggles bookmark state on [segment]. Returns the created [Bookmark] when
  /// added, or `null` when an existing bookmark was removed.
  Future<Bookmark?> toggleBookmark({
    required String bookId,
    required TextSegment segment,
    String? label,
  }) async {
    final Bookmark? existing = await _bookmarkDao.getBookmarkForSegment(
      segment.id,
    );
    if (existing != null) {
      await _bookmarkDao.deleteBookmark(existing.id);
      return null;
    }
    return addBookmark(bookId: bookId, segment: segment, label: label);
  }

  /// Deletes a single bookmark by its ID.
  Future<void> deleteBookmark(String bookmarkId) async {
    await _bookmarkDao.deleteBookmark(bookmarkId);
  }

  /// Formats a clean preview snippet from a segment's content.
  static String buildExcerpt(String content, {int maxLength = 120}) {
    final String normalized = content.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (normalized.length <= maxLength) {
      return normalized;
    }
    return '${normalized.substring(0, maxLength - 1).trimRight()}…';
  }

  static String? _cleanOptionalLabel(String? label) {
    if (label == null) return null;
    final String trimmed = label.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

final Provider<ReaderRepository> readerRepositoryProvider =
    Provider<ReaderRepository>((ref) {
      return ReaderRepository(
        bookDao: ref.watch(bookDaoProvider),
        segmentDao: ref.watch(segmentDaoProvider),
        progressDao: ref.watch(progressDaoProvider),
        bookmarkDao: ref.watch(bookmarkDaoProvider),
        onProgressSaved: () {
          try {
            ref.read(progressRevisionProvider.notifier).state++;
          } catch (_) {
            // Safe guard if container is tearing down during app shutdown.
          }
        },
      );
    });
