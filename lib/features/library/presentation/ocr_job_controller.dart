import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/core/errors/error_mapper.dart';
import 'package:narra/features/library/data/library_repository.dart';
import 'package:narra/features/library/data/pdf_ocr_service.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';

const Object _sentinel = Object();

/// Lifecycle state of the app-wide single-slot offline OCR worker.
enum OcrJobStatus {
  idle,
  running,
  stopping,
  completed,
  pausedPartial,
  failed,
}

/// Immutable state describing the currently active or most recently finished
/// offline PDF OCR job.
class OcrJobState {
  const OcrJobState({
    this.status = OcrJobStatus.idle,
    this.bookId,
    this.bookTitle,
    this.processedPages = 0,
    this.flushedPages = 0,
    this.totalPages = 0,
    this.totalSegments = 0,
    this.isInBackground = false,
    this.lastResult,
    this.errorMessage,
    this.batchRevision = 0,
  });

  const OcrJobState.idle({this.batchRevision = 0})
    : status = OcrJobStatus.idle,
      bookId = null,
      bookTitle = null,
      processedPages = 0,
      flushedPages = 0,
      totalPages = 0,
      totalSegments = 0,
      isInBackground = false,
      lastResult = null,
      errorMessage = null;

  final OcrJobStatus status;
  final String? bookId;
  final String? bookTitle;
  final int processedPages;
  final int flushedPages;
  final int totalPages;
  final int totalSegments;
  final bool isInBackground;
  final PdfOcrResult? lastResult;
  final String? errorMessage;
  final int batchRevision;

  bool get isActive =>
      status == OcrJobStatus.running || status == OcrJobStatus.stopping;

  bool get isStopping => status == OcrJobStatus.stopping;

  bool isRunningFor(String id) => isActive && bookId == id;

  double get fraction => totalPages > 0
      ? (processedPages / totalPages).clamp(0.0, 1.0).toDouble()
      : 0.0;

  int get percent => (fraction * 100).round().clamp(0, 100);

  OcrJobState copyWith({
    OcrJobStatus? status,
    Object? bookId = _sentinel,
    Object? bookTitle = _sentinel,
    int? processedPages,
    int? flushedPages,
    int? totalPages,
    int? totalSegments,
    bool? isInBackground,
    Object? lastResult = _sentinel,
    Object? errorMessage = _sentinel,
    int? batchRevision,
  }) {
    return OcrJobState(
      status: status ?? this.status,
      bookId: identical(bookId, _sentinel) ? this.bookId : bookId as String?,
      bookTitle: identical(bookTitle, _sentinel)
          ? this.bookTitle
          : bookTitle as String?,
      processedPages: processedPages ?? this.processedPages,
      flushedPages: flushedPages ?? this.flushedPages,
      totalPages: totalPages ?? this.totalPages,
      totalSegments: totalSegments ?? this.totalSegments,
      isInBackground: isInBackground ?? this.isInBackground,
      lastResult: identical(lastResult, _sentinel)
          ? this.lastResult
          : lastResult as PdfOcrResult?,
      errorMessage: identical(errorMessage, _sentinel)
          ? this.errorMessage
          : errorMessage as String?,
      batchRevision: batchRevision ?? this.batchRevision,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is OcrJobState &&
        other.status == status &&
        other.bookId == bookId &&
        other.bookTitle == bookTitle &&
        other.processedPages == processedPages &&
        other.flushedPages == flushedPages &&
        other.totalPages == totalPages &&
        other.totalSegments == totalSegments &&
        other.isInBackground == isInBackground &&
        other.lastResult == lastResult &&
        other.errorMessage == errorMessage &&
        other.batchRevision == batchRevision;
  }

  @override
  int get hashCode => Object.hash(
    status,
    bookId,
    bookTitle,
    processedPages,
    flushedPages,
    totalPages,
    totalSegments,
    isInBackground,
    lastResult,
    errorMessage,
    batchRevision,
  );
}

/// Global Riverpod provider coordinating the single active offline OCR job so
/// users can move OCR to the in-app background, pause/resume across sessions,
/// and receive incremental batch updates in Library, Home, and Reader.
final NotifierProvider<OcrJobController, OcrJobState>
ocrJobControllerProvider = NotifierProvider<OcrJobController, OcrJobState>(
  OcrJobController.new,
);

class OcrJobController extends Notifier<OcrJobState> {
  PdfOcrCancellationToken? _activeToken;
  Future<PdfOcrResult?>? _activeFuture;
  bool _disposed = false;

  @override
  OcrJobState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _activeToken?.stopAndKeepPartial();
    });
    return const OcrJobState.idle();
  }

  /// Starts or resumes offline OCR for [bookId].
  ///
  /// - If an OCR job is already active for the SAME [bookId], attaches to the
  ///   in-flight run (bringing it to foreground if `startInBackground == false`).
  /// - If an OCR job is active for a DIFFERENT book, refuses cleanly and
  ///   returns `null` without disturbing the running job.
  Future<PdfOcrResult?> startOrResumeOcr(
    String bookId, {
    bool startInBackground = false,
    PdfOcrCancellationToken? cancelToken,
  }) async {
    if (state.isActive) {
      if (state.bookId == bookId) {
        if (!startInBackground && state.isInBackground) {
          state = state.copyWith(isInBackground: false);
        }
        return _activeFuture;
      }
      return null;
    }

    final LibraryRepository repository = ref.read(libraryRepositoryProvider);
    final PdfOcrService ocrService = ref.read(pdfOcrServiceProvider);
    final StateController<PdfOcrProgress?> progressNotifier = ref.read(
      pdfOcrProgressProvider.notifier,
    );
    final StateController<int> revisionNotifier = ref.read(
      progressRevisionProvider.notifier,
    );

    final BookWithProgress? existing = await repository.getBookWithProgress(
      bookId,
    );
    if (existing == null || _disposed) {
      return null;
    }

    final Book book = existing.book;
    final PdfOcrCancellationToken token =
        cancelToken ?? PdfOcrCancellationToken();
    _activeToken = token;

    final int initialProcessed = book.pageCount > 0
        ? book.ocrCompletedPages.clamp(0, book.pageCount)
        : book.ocrCompletedPages;

    state = OcrJobState(
      status: OcrJobStatus.running,
      bookId: book.id,
      bookTitle: book.title,
      processedPages: initialProcessed,
      flushedPages: initialProcessed,
      totalPages: book.pageCount,
      totalSegments: book.segmentCount,
      isInBackground: startInBackground,
      batchRevision: state.batchRevision,
    );

    progressNotifier.state = PdfOcrProgress(
      bookId: book.id,
      processedPages: initialProcessed,
      totalPages: book.pageCount,
      flushedPages: initialProcessed,
      totalSegmentsSoFar: book.segmentCount,
    );

    final Future<PdfOcrResult?> runFuture = _executeOcr(
      book: book,
      token: token,
      ocrService: ocrService,
      progressNotifier: progressNotifier,
      revisionNotifier: revisionNotifier,
    );
    _activeFuture = runFuture;
    return runFuture;
  }

  Future<PdfOcrResult?> _executeOcr({
    required Book book,
    required PdfOcrCancellationToken token,
    required PdfOcrService ocrService,
    required StateController<PdfOcrProgress?> progressNotifier,
    required StateController<int> revisionNotifier,
  }) async {
    try {
      final PdfOcrResult? result = await ocrService.runOcrForBook(
        book,
        cancelToken: token,
        onProgress: (PdfOcrProgress progress) {
          progressNotifier.state = progress;
          if (_disposed) return;
          state = state.copyWith(
            processedPages: progress.processedPages,
            flushedPages: progress.flushedPages,
            totalPages: progress.totalPages,
            totalSegments: progress.totalSegmentsSoFar,
          );
        },
        onBatchFlushed: (PdfOcrBatchFlushed batch) {
          if (_disposed) return;
          state = state.copyWith(
            flushedPages: batch.flushedPages,
            totalPages: batch.totalPages,
            totalSegments: batch.totalSegmentCount,
            batchRevision: state.batchRevision + 1,
          );
          revisionNotifier.state++;
        },
      );

      progressNotifier.state = null;
      if (_disposed) return result;

      if (result == null) {
        state = OcrJobState.idle(batchRevision: state.batchRevision);
        return null;
      }

      state = state.copyWith(
        status: result.wasPartial
            ? OcrJobStatus.pausedPartial
            : OcrJobStatus.completed,
        processedPages: result.processedPages,
        flushedPages: result.processedPages,
        totalPages: result.totalPages,
        totalSegments: result.segmentCount,
        lastResult: result,
        errorMessage: null,
        batchRevision: state.batchRevision + 1,
      );
      revisionNotifier.state++;
      return result;
    } catch (error) {
      progressNotifier.state = null;
      final UserFacingError mapped = ErrorMapper.toUserFacingError(error);
      final bool runningInBackground = !_disposed && state.isInBackground;
      if (!_disposed) {
        state = state.copyWith(
          status: OcrJobStatus.failed,
          errorMessage: mapped.fullDescription,
        );
      }
      if (!runningInBackground) {
        rethrow;
      }
      return null;
    } finally {
      progressNotifier.state = null;
      if (identical(_activeToken, token)) {
        _activeToken = null;
        _activeFuture = null;
      }
    }
  }

  /// Detaches the active OCR job from the modal dialog so it continues in-app
  /// while the user browses Home, Library, or reads already-extracted pages.
  void moveToBackground() {
    if (!state.isActive) return;
    state = state.copyWith(isInBackground: true);
  }

  /// Requests a cooperative partial stop: flushes pages scanned so far and
  /// preserves them so the user can read or resume later.
  void pauseAndSave() {
    if (!state.isActive) return;
    state = state.copyWith(status: OcrJobStatus.stopping);
    _activeToken?.stopAndKeepPartial();
  }

  /// Requests cancellation of the active OCR job.
  void cancelCurrent() {
    if (!state.isActive) return;
    state = state.copyWith(status: OcrJobStatus.stopping);
    _activeToken?.cancel();
  }

  /// Cancels and awaits teardown if OCR is currently running for [bookId] so
  /// deleting a book never races with SQLite batch flushes or temp files.
  Future<void> cancelIfRunningForBook(String bookId) async {
    if (!state.isRunningFor(bookId)) return;
    final Future<PdfOcrResult?>? pending = _activeFuture;
    cancelCurrent();
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
    }
    if (!_disposed && state.bookId == bookId) {
      state = OcrJobState.idle(batchRevision: state.batchRevision);
    }
  }

  /// Clears terminal (`completed`, `pausedPartial`, `failed`) UI banners/notices
  /// once acknowledged by the shell or caller.
  void acknowledgeTerminalState() {
    if (!state.isActive && state.status != OcrJobStatus.idle) {
      state = OcrJobState.idle(batchRevision: state.batchRevision);
    }
  }
}
