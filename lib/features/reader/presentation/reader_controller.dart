import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/reader/data/reader_repository.dart';
import 'package:narra/features/reader/domain/bookmark.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';
import 'package:narra/features/reader/domain/text_segment.dart';

/// Raised when [ReaderController] attempts to open a book that no longer exists
/// in the local library (e.g. deleted book opened from a stale route).
class BookNotFoundException implements Exception {
  const BookNotFoundException(this.bookId);

  final String bookId;

  @override
  String toString() => 'BookNotFoundException: Book $bookId was not found.';
}

/// Viewing mode inside [ReaderScreen].
enum ReaderViewMode { text, pdfPage }

/// Immutable UI state managed by [ReaderController].
class ReaderViewState {
  const ReaderViewState({
    required this.book,
    required this.segments,
    required this.progress,
    required this.bookmarks,
    required this.chapters,
    required this.currentSegmentIndex,
    required this.currentPage,
    this.viewMode = ReaderViewMode.text,
    this.isChromeVisible = true,
    this.isAutoScrollPausedByUser = false,
  });

  final Book book;
  final List<TextSegment> segments;
  final ReadingProgress? progress;
  final List<Bookmark> bookmarks;
  final List<ChapterEntry> chapters;
  final int currentSegmentIndex;
  final int currentPage;
  final ReaderViewMode viewMode;
  final bool isChromeVisible;
  final bool isAutoScrollPausedByUser;

  bool get isImageOnlyScan => segments.isEmpty;

  TextSegment? get currentSegment {
    if (segments.isEmpty) return null;
    final int safeIndex = currentSegmentIndex.clamp(0, segments.length - 1);
    return segments[safeIndex];
  }

  Set<String> get bookmarkedSegmentIds =>
      bookmarks.map((Bookmark b) => b.segmentId).toSet();

  bool get isCurrentSegmentBookmarked {
    final TextSegment? current = currentSegment;
    if (current == null) return false;
    return bookmarks.any((Bookmark b) => b.segmentId == current.id);
  }

  int get totalPages {
    if (book.pageCount > 0) return book.pageCount;
    int maxPage = 1;
    for (final TextSegment segment in segments) {
      final int page = segment.pageNumber ?? 1;
      if (page > maxPage) maxPage = page;
    }
    return maxPage;
  }

  double get progressPercent {
    if (segments.isEmpty) {
      if (totalPages <= 0) return 0.0;
      return (currentPage / totalPages).clamp(0.0, 1.0).toDouble();
    }
    if (segments.length == 1) return 1.0;
    return (currentSegmentIndex / (segments.length - 1)).clamp(0.0, 1.0);
  }

  /// Finds the index of the first segment on [pageNumber], or the nearest
  /// segment when a page contains no extracted text.
  int findSegmentIndexForPage(int pageNumber) {
    if (segments.isEmpty) return 0;
    int? fallbackIndex;
    for (int i = 0; i < segments.length; i++) {
      final int? segPage = segments[i].pageNumber;
      if (segPage == null) continue;
      if (segPage == pageNumber) return i;
      if (segPage < pageNumber) {
        fallbackIndex = i;
      } else if (segPage > pageNumber) {
        return fallbackIndex ?? i;
      }
    }
    return fallbackIndex ?? (segments.length - 1);
  }

  /// Finds the segment index for a saved [bookmark], falling back to its page.
  int findSegmentIndexForBookmark(Bookmark bookmark) {
    for (int i = 0; i < segments.length; i++) {
      if (segments[i].id == bookmark.segmentId) {
        return i;
      }
    }
    return findSegmentIndexForPage(bookmark.pageNumber);
  }

  ReaderViewState copyWith({
    Book? book,
    List<TextSegment>? segments,
    ReadingProgress? progress,
    List<Bookmark>? bookmarks,
    List<ChapterEntry>? chapters,
    int? currentSegmentIndex,
    int? currentPage,
    ReaderViewMode? viewMode,
    bool? isChromeVisible,
    bool? isAutoScrollPausedByUser,
  }) {
    return ReaderViewState(
      book: book ?? this.book,
      segments: segments ?? this.segments,
      progress: progress ?? this.progress,
      bookmarks: bookmarks ?? this.bookmarks,
      chapters: chapters ?? this.chapters,
      currentSegmentIndex: currentSegmentIndex ?? this.currentSegmentIndex,
      currentPage: currentPage ?? this.currentPage,
      viewMode: viewMode ?? this.viewMode,
      isChromeVisible: isChromeVisible ?? this.isChromeVisible,
      isAutoScrollPausedByUser:
          isAutoScrollPausedByUser ?? this.isAutoScrollPausedByUser,
    );
  }
}

/// Manages book loading, dual-mode viewing state, bookmarks, and debounced
/// local progress persistence for a single open book.
class ReaderController
    extends AutoDisposeFamilyAsyncNotifier<ReaderViewState, String> {
  static const Duration _saveDebounceDuration = Duration(milliseconds: 650);

  Timer? _saveDebounceTimer;
  bool _hasUnsavedPosition = false;
  bool _isDisposed = false;
  ReaderViewState? _lastState;

  void _setData(ReaderViewState next) {
    _lastState = next;
    state = AsyncData<ReaderViewState>(next);
  }

  @override
  Future<ReaderViewState> build(String arg) async {
    _isDisposed = false;
    _lastState = null;
    final ReaderRepository repository = ref.watch(readerRepositoryProvider);

    ref.onDispose(() {
      _isDisposed = true;
      _saveDebounceTimer?.cancel();
      _saveDebounceTimer = null;
      final ReaderViewState? snapshot = _lastState;
      if (_hasUnsavedPosition && snapshot != null) {
        _hasUnsavedPosition = false;
        unawaited(
          repository
              .saveProgress(
                bookId: snapshot.book.id,
                segmentIndex: snapshot.currentSegmentIndex,
                segments: snapshot.segments,
                pageNumberOverride: snapshot.currentPage,
                totalPages: snapshot.totalPages,
              )
              .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
        );
      }
    });

    final ReaderBookData? data = await repository.loadBookData(arg);
    if (data == null) {
      throw BookNotFoundException(arg);
    }

    final bool isImageOnlyScan = data.segments.isEmpty;
    final int restoredIndex = _resolveInitialSegmentIndex(
      segments: data.segments,
      progress: data.progress,
    );
    final int maxPages = data.book.pageCount > 0 ? data.book.pageCount : 999999;
    final int restoredPage = _resolveInitialPage(
      segments: data.segments,
      progress: data.progress,
      segmentIndex: restoredIndex,
      maxPage: maxPages,
    );

    final ReaderViewState initialState = ReaderViewState(
      book: data.book,
      segments: data.segments,
      progress: data.progress,
      bookmarks: data.bookmarks,
      chapters: data.chapters,
      currentSegmentIndex: restoredIndex,
      currentPage: restoredPage,
      viewMode: isImageOnlyScan ? ReaderViewMode.pdfPage : ReaderViewMode.text,
    );
    _lastState = initialState;
    return initialState;
  }

  int _resolveInitialSegmentIndex({
    required List<TextSegment> segments,
    required ReadingProgress? progress,
  }) {
    if (segments.isEmpty || progress == null) return 0;

    final String? savedId = progress.currentSegmentId;
    if (savedId != null && savedId.isNotEmpty) {
      for (int i = 0; i < segments.length; i++) {
        if (segments[i].id == savedId) {
          return i;
        }
      }
    }

    return progress.currentSegmentIndex.clamp(0, segments.length - 1);
  }

  int _resolveInitialPage({
    required List<TextSegment> segments,
    required ReadingProgress? progress,
    required int segmentIndex,
    int maxPage = 999999,
  }) {
    if (segments.isNotEmpty) {
      final int? segPage = segments[segmentIndex].pageNumber;
      if (segPage != null && segPage >= 1) {
        return segPage.clamp(1, maxPage);
      }
    }
    return (progress?.currentPage ?? 1).clamp(1, maxPage);
  }

  void setViewMode(ReaderViewMode mode) {
    final ReaderViewState? current = state.valueOrNull;
    if (current == null || current.viewMode == mode) return;

    int nextSegmentIndex = current.currentSegmentIndex;
    if (mode == ReaderViewMode.text && current.segments.isNotEmpty) {
      final int? currentSegPage = current.currentSegment?.pageNumber;
      if (currentSegPage != current.currentPage) {
        nextSegmentIndex = current.findSegmentIndexForPage(current.currentPage);
      }
    }

    _setData(
      current.copyWith(
        viewMode: mode,
        currentSegmentIndex: nextSegmentIndex,
        isAutoScrollPausedByUser: false,
      ),
    );
  }

  void toggleChrome() {
    final ReaderViewState? current = state.valueOrNull;
    if (current == null) return;
    _setData(
      current.copyWith(isChromeVisible: !current.isChromeVisible),
    );
  }

  void setChromeVisible(bool visible) {
    final ReaderViewState? current = state.valueOrNull;
    if (current == null || current.isChromeVisible == visible) return;
    _setData(
      current.copyWith(isChromeVisible: visible),
    );
  }

  void setAutoScrollPausedByUser(bool paused) {
    final ReaderViewState? current = state.valueOrNull;
    if (current == null || current.isAutoScrollPausedByUser == paused) return;
    _setData(
      current.copyWith(isAutoScrollPausedByUser: paused),
    );
  }

  /// Updates position when the user manually scrolls the Read-Along list.
  void updatePositionFromScroll(int segmentIndex) {
    final ReaderViewState? current = state.valueOrNull;
    if (current == null || current.segments.isEmpty) return;

    final int clamped = segmentIndex.clamp(0, current.segments.length - 1);
    final int nextPage =
        current.segments[clamped].pageNumber ?? current.currentPage;

    if (clamped == current.currentSegmentIndex &&
        nextPage == current.currentPage) {
      return;
    }

    _setData(
      current.copyWith(currentSegmentIndex: clamped, currentPage: nextPage),
    );
    _scheduleDebouncedSave();
  }

  /// Updates position when the user scrolls/changes page in PDF Page View.
  void updatePositionFromPdfPage(int pageNumber) {
    final ReaderViewState? current = state.valueOrNull;
    if (current == null) return;

    final int clampedPage = pageNumber.clamp(1, current.totalPages);
    final int mappedSegmentIndex = current.findSegmentIndexForPage(clampedPage);

    if (clampedPage == current.currentPage &&
        mappedSegmentIndex == current.currentSegmentIndex) {
      return;
    }

    _setData(
      current.copyWith(
        currentPage: clampedPage,
        currentSegmentIndex: mappedSegmentIndex,
      ),
    );
    _scheduleDebouncedSave();
  }

  /// Syncs reader state with active narration progress without scheduling an
  /// unnecessary duplicate write (NarrationController already persists).
  void syncPositionFromNarration(int segmentIndex) {
    final ReaderViewState? current = state.valueOrNull;
    if (current == null || current.segments.isEmpty) return;

    final int clamped = segmentIndex.clamp(0, current.segments.length - 1);
    final int nextPage =
        current.segments[clamped].pageNumber ?? current.currentPage;

    if (clamped == current.currentSegmentIndex &&
        nextPage == current.currentPage) {
      return;
    }

    _setData(
      current.copyWith(currentSegmentIndex: clamped, currentPage: nextPage),
    );
  }

  /// Immediately updates reading position (e.g., segment tap, chapter jump,
  /// bookmark jump) and persists to SQLite right away.
  Future<void> jumpToSegment(int segmentIndex) async {
    final ReaderViewState? current = state.valueOrNull;
    if (current == null || current.segments.isEmpty) return;

    final int clamped = segmentIndex.clamp(0, current.segments.length - 1);
    final int nextPage =
        current.segments[clamped].pageNumber ?? current.currentPage;

    _setData(
      current.copyWith(
        currentSegmentIndex: clamped,
        currentPage: nextPage,
        isAutoScrollPausedByUser: false,
      ),
    );
    await persistProgressNow();
  }

  /// Persists the current reading position immediately and cancels any pending
  /// debounced timer.
  Future<void> persistProgressNow({
    int? segmentIndexOverride,
    int? pageNumberOverride,
  }) async {
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = null;

    final ReaderViewState? current = state.valueOrNull;
    if (current == null) return;

    _hasUnsavedPosition = false;
    final int targetIndex = segmentIndexOverride ?? current.currentSegmentIndex;
    final int targetPage = pageNumberOverride ?? current.currentPage;

    final ReaderRepository repository = ref.read(readerRepositoryProvider);
    try {
      final ReadingProgress saved = await repository.saveProgress(
        bookId: current.book.id,
        segmentIndex: targetIndex,
        segments: current.segments,
        pageNumberOverride: targetPage,
        totalPages: current.totalPages,
      );

      if (!_isDisposed) {
        final ReaderViewState? latest = state.valueOrNull;
        if (latest != null) {
          _setData(latest.copyWith(progress: saved));
        }
      }
    } catch (_) {
      // Ignore persistence errors during teardown or if book was deleted.
    }
  }

  /// Reloads book metadata, segments, and detected chapters from SQLite after
  /// an incremental OCR batch flush without triggering an `AsyncLoading`
  /// flicker or losing the reader's current scroll/segment/viewMode state.
  Future<ReaderViewState?> refreshFromOcrFlush() async {
    if (_isDisposed) return null;
    final ReaderViewState? current = state.valueOrNull ?? _lastState;
    if (current == null) return null;

    final ReaderBookData? data = await ref
        .read(readerRepositoryProvider)
        .loadBookData(arg);
    if (_isDisposed || data == null) return null;

    final ReaderViewState latest = state.valueOrNull ?? _lastState ?? current;
    final int safeSegmentIndex = data.segments.isEmpty
        ? 0
        : latest.currentSegmentIndex.clamp(0, data.segments.length - 1);

    final ReaderViewState updated = latest.copyWith(
      book: data.book,
      segments: data.segments,
      chapters: data.chapters,
      bookmarks: data.bookmarks,
      progress: data.progress ?? latest.progress,
      currentSegmentIndex: safeSegmentIndex,
    );
    _setData(updated);
    return updated;
  }

  /// Adds or removes a bookmark for [segment]. Returns `true` if added,
  /// `false` if removed.
  Future<bool> toggleBookmarkForSegment(
    TextSegment segment, {
    String? label,
  }) async {
    final ReaderViewState? current = state.valueOrNull;
    if (current == null) return false;

    final ReaderRepository repository = ref.read(readerRepositoryProvider);
    final Bookmark? created = await repository.toggleBookmark(
      bookId: current.book.id,
      segment: segment,
      label: label,
    );

    final List<Bookmark> refreshed = await repository.getBookmarks(
      current.book.id,
    );
    if (!_isDisposed) {
      final ReaderViewState? latest = state.valueOrNull;
      if (latest != null) {
        _setData(latest.copyWith(bookmarks: refreshed));
      }
    }
    return created != null;
  }

  /// Adds (or updates label on) a bookmark for [segment].
  Future<Bookmark?> addBookmarkForSegment(
    TextSegment segment, {
    String? label,
  }) async {
    final ReaderViewState? current = state.valueOrNull;
    if (current == null) return null;

    final ReaderRepository repository = ref.read(readerRepositoryProvider);
    final Bookmark saved = await repository.addBookmark(
      bookId: current.book.id,
      segment: segment,
      label: label,
    );
    final List<Bookmark> refreshed = await repository.getBookmarks(
      current.book.id,
    );
    if (!_isDisposed) {
      final ReaderViewState? latest = state.valueOrNull;
      if (latest != null) {
        _setData(latest.copyWith(bookmarks: refreshed));
      }
    }
    return saved;
  }

  /// Deletes a bookmark by ID and refreshes state.
  Future<void> deleteBookmark(String bookmarkId) async {
    final ReaderViewState? current = state.valueOrNull;
    if (current == null) return;

    final ReaderRepository repository = ref.read(readerRepositoryProvider);
    await repository.deleteBookmark(bookmarkId);
    final List<Bookmark> refreshed = await repository.getBookmarks(
      current.book.id,
    );
    if (!_isDisposed) {
      final ReaderViewState? latest = state.valueOrNull;
      if (latest != null) {
        _setData(latest.copyWith(bookmarks: refreshed));
      }
    }
  }

  void _scheduleDebouncedSave() {
    _hasUnsavedPosition = true;
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = Timer(_saveDebounceDuration, () {
      if (_isDisposed) return;
      unawaited(
        persistProgressNow().then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {},
        ),
      );
    });
  }
}

final readerControllerProvider = AsyncNotifierProvider.autoDispose
    .family<ReaderController, ReaderViewState, String>(ReaderController.new);
