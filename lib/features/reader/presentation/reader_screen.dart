import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:narra/app/theme/app_theme.dart';
import 'package:narra/app/theme/app_typography.dart';
import 'package:narra/core/errors/error_mapper.dart';
import 'package:narra/features/library/data/pdf_ocr_service.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/presentation/ocr_job_controller.dart';
import 'package:narra/features/library/presentation/widgets/ocr_background_banner.dart';
import 'package:narra/features/library/presentation/widgets/ocr_progress_dialog.dart';
import 'package:narra/features/library/presentation/widgets/pdf_scan_badge.dart';
import 'package:narra/features/narration/domain/playback_state.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:narra/features/narration/presentation/widgets/speed_control_sheet.dart';
import 'package:narra/features/reader/data/chapter_detector.dart';
import 'package:narra/features/reader/domain/bookmark.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/features/reader/presentation/reader_controller.dart';
import 'package:narra/features/reader/presentation/widgets/bookmark_sheet.dart';
import 'package:narra/features/reader/presentation/widgets/chapter_toc_sheet.dart';
import 'package:narra/features/reader/presentation/widgets/reader_appearance_sheet.dart';
import 'package:narra/features/reader/presentation/widgets/reader_controls_bar.dart';
import 'package:narra/features/reader/presentation/widgets/reader_pdf_view.dart';
import 'package:narra/features/reader/presentation/widgets/reader_segment_tile.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:narra/features/settings/presentation/settings_controller.dart';
import 'package:narra/shared/widgets/state_views.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:scrollview_observer/scrollview_observer.dart';

/// Immersive dual-mode Reader screen supporting synchronized Read-Along Text
/// mode (with active segment + word-level highlight & auto-scroll) and full
/// PDF Page View (`pdfrx`).
class ReaderScreen extends ConsumerStatefulWidget {
  const ReaderScreen({
    super.key,
    required this.bookId,
    this.autoPlay = false,
  });

  final String bookId;
  final bool autoPlay;

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen>
    with WidgetsBindingObserver {
  late final ScrollController _scrollController;
  late final ListObserverController _observerController;
  late final PdfViewerController _pdfViewerController;

  bool _hasInitializedSession = false;
  bool _isProgrammaticScroll = false;
  bool _isSyncingPdfPage = false;
  String? _lastShownVoiceFallbackNotice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController = ScrollController();
    _observerController = ListObserverController(controller: _scrollController);
    _pdfViewerController = PdfViewerController();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      unawaited(_persistProgressSilently());
    }
  }

  Future<void> _persistProgressSilently() async {
    if (!mounted) return;
    try {
      await ref
          .read(readerControllerProvider(widget.bookId).notifier)
          .persistProgressNow();
    } catch (_) {
      // Best-effort persistence on lifecycle transition.
    }
  }

  void _initializeSessionIfNeeded(ReaderViewState readerState) {
    if (_hasInitializedSession) return;
    _hasInitializedSession = true;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
      unawaited(_syncInitialNarrationAndPosition(readerState));
    });
  }

  Future<void> _syncInitialNarrationAndPosition(
    ReaderViewState readerState,
  ) async {
    final PlaybackState playback = ref.read(narrationControllerProvider);
    final NarrationController narrationCtrl = ref.read(
      narrationControllerProvider.notifier,
    );
    final ReaderController readerCtrl = ref.read(
      readerControllerProvider(widget.bookId).notifier,
    );

    final bool isSameBookActive =
        !readerState.isImageOnlyScan &&
        playback.book?.id == readerState.book.id &&
        (playback.isPlaying ||
            playback.isPaused ||
            playback.status == PlaybackStatus.loading);

    int initialScrollIndex = readerState.currentSegmentIndex;

    if (readerState.isImageOnlyScan) {
      // Scan-only PDF: never auto-play or load empty segments into narration.
      unawaited(
        readerCtrl.persistProgressNow(
          segmentIndexOverride: 0,
          pageNumberOverride: readerState.currentPage,
        ),
      );
      if (readerState.viewMode == ReaderViewMode.pdfPage) {
        unawaited(_syncPdfToPage(readerState.currentPage));
      }
      return;
    }

    if (isSameBookActive) {
      // Preserve active narration session and align reader viewport to it.
      initialScrollIndex = playback.currentIndex.clamp(
        0,
        readerState.segments.length - 1,
      );
      readerCtrl.syncPositionFromNarration(initialScrollIndex);
      if (widget.autoPlay && !playback.isPlaying) {
        unawaited(narrationCtrl.play());
      }
    } else {
      unawaited(
        narrationCtrl.loadBook(
          readerState.book,
          readerState.segments,
          initialIndex: initialScrollIndex,
          autoPlay: widget.autoPlay,
        ),
      );
    }

    // Record last_opened_at so Home's Continue Reading updates immediately.
    unawaited(
      readerCtrl.persistProgressNow(segmentIndexOverride: initialScrollIndex),
    );

    if (initialScrollIndex > 0 && readerState.viewMode == ReaderViewMode.text) {
      await _jumpToSegmentInList(initialScrollIndex);
    }
  }

  Future<void> _jumpToSegmentInList(int index) async {
    if (!mounted || !_scrollController.hasClients) return;
    _isProgrammaticScroll = true;
    try {
      await _observerController.jumpTo(index: index, alignment: 0.16);
    } catch (_) {
      // Observer may not be attached yet if list is empty or switching modes.
    } finally {
      _isProgrammaticScroll = false;
    }
  }

  Future<void> _animateToSegmentInList(int index) async {
    if (!mounted || !_scrollController.hasClients) return;
    _isProgrammaticScroll = true;
    try {
      await _observerController.animateTo(
        index: index,
        duration: const Duration(milliseconds: 340),
        curve: Curves.easeOutCubic,
        alignment: 0.24,
      );
    } catch (_) {
      // Safely ignore if list unmounted mid-animation.
    } finally {
      _isProgrammaticScroll = false;
    }
  }

  Future<void> _syncPdfToPage(int pageNumber) async {
    if (!_pdfViewerController.isReady) return;
    final int clamped = pageNumber.clamp(1, _pdfViewerController.pageCount);
    if (_pdfViewerController.pageNumber == clamped) return;

    _isSyncingPdfPage = true;
    try {
      await _pdfViewerController.goToPage(
        pageNumber: clamped,
        duration: const Duration(milliseconds: 220),
      );
    } catch (_) {
      // Ignore transient PDF navigation errors if viewer detaches.
    } finally {
      _isSyncingPdfPage = false;
    }
  }

  Future<void> _ensureBookLoadedInNarration(
    ReaderViewState readerState, {
    bool autoPlay = false,
  }) async {
    if (readerState.segments.isEmpty) return;
    final PlaybackState playback = ref.read(narrationControllerProvider);
    if (playback.book?.id != readerState.book.id) {
      await ref
          .read(narrationControllerProvider.notifier)
          .loadBook(
            readerState.book,
            readerState.segments,
            initialIndex: readerState.currentSegmentIndex,
            autoPlay: autoPlay,
          );
    }
  }

  bool _isNarrationSessionDriving(PlaybackState playback, String bookId) {
    return playback.book?.id == bookId &&
        (playback.isPlaying ||
            playback.isPaused ||
            playback.status == PlaybackStatus.loading);
  }

  Future<void> _handleSegmentTap(
    ReaderViewState readerState,
    int index,
  ) async {
    final PlaybackState playback = ref.read(narrationControllerProvider);
    final bool isNarrationDriving = _isNarrationSessionDriving(
      playback,
      readerState.book.id,
    );
    final int activeIndex = isNarrationDriving
        ? playback.currentIndex
        : readerState.currentSegmentIndex;

    // Tapping the already-active segment toggles immersive chrome cleanly.
    if (index == activeIndex) {
      ref.read(readerControllerProvider(widget.bookId).notifier).toggleChrome();
      return;
    }

    await _handleJumpToSegment(readerState, index, scrollToItem: false);
  }

  Future<void> _handleJumpToSegment(
    ReaderViewState readerState,
    int index, {
    bool scrollToItem = true,
  }) async {
    if (readerState.segments.isEmpty) return;
    final int safeIndex = index.clamp(0, readerState.segments.length - 1);

    await ref
        .read(readerControllerProvider(widget.bookId).notifier)
        .jumpToSegment(safeIndex);

    final PlaybackState playback = ref.read(narrationControllerProvider);
    final NarrationController narrationCtrl = ref.read(
      narrationControllerProvider.notifier,
    );

    if (playback.book?.id == readerState.book.id) {
      await narrationCtrl.jumpToSegment(
        safeIndex,
        autoPlay: playback.isPlaying,
      );
    } else {
      await narrationCtrl.loadBook(
        readerState.book,
        readerState.segments,
        initialIndex: safeIndex,
        autoPlay: false,
      );
    }

    if (scrollToItem && readerState.viewMode == ReaderViewMode.text) {
      await _animateToSegmentInList(safeIndex);
    } else if (readerState.viewMode == ReaderViewMode.pdfPage) {
      final int? targetPage = readerState.segments[safeIndex].pageNumber;
      if (targetPage != null) {
        await _syncPdfToPage(targetPage);
      }
    }
  }

  Future<void> _handleJumpToPage(
    ReaderViewState readerState,
    int pageNumber,
  ) async {
    final int safePage = pageNumber.clamp(1, readerState.totalPages);
    if (readerState.viewMode == ReaderViewMode.pdfPage ||
        readerState.isImageOnlyScan) {
      final ReaderController controller = ref.read(
        readerControllerProvider(widget.bookId).notifier,
      );
      if (readerState.viewMode != ReaderViewMode.pdfPage) {
        controller.setViewMode(ReaderViewMode.pdfPage);
      }
      controller.updatePositionFromPdfPage(safePage);
      await _syncPdfToPage(safePage);
      await _persistProgressSilently();
      return;
    }

    final int targetSegment = readerState.findSegmentIndexForPage(safePage);
    await _handleJumpToSegment(readerState, targetSegment);
  }

  Future<void> _handleTogglePlayPause(ReaderViewState readerState) async {
    if (readerState.segments.isEmpty) return;
    final PlaybackState playback = ref.read(narrationControllerProvider);
    final NarrationController narrationCtrl = ref.read(
      narrationControllerProvider.notifier,
    );

    if (playback.book?.id != readerState.book.id) {
      await narrationCtrl.loadBook(
        readerState.book,
        readerState.segments,
        initialIndex: readerState.currentSegmentIndex,
        autoPlay: true,
      );
      return;
    }

    // If narration was idle/stopped at a different index than where the user
    // scrolled manually, align narration to the reader's current segment.
    if (!playback.isPlaying &&
        !playback.isPaused &&
        playback.currentIndex != readerState.currentSegmentIndex) {
      await narrationCtrl.jumpToSegment(
        readerState.currentSegmentIndex,
        autoPlay: true,
      );
      return;
    }

    await narrationCtrl.togglePlayPause();
  }

  Future<void> _handlePreviousSegment(ReaderViewState readerState) async {
    if (readerState.segments.isEmpty) return;
    final PlaybackState playback = ref.read(narrationControllerProvider);
    if (_isNarrationSessionDriving(playback, readerState.book.id)) {
      await ref.read(narrationControllerProvider.notifier).previousSegment();
    } else {
      await _handleJumpToSegment(
        readerState,
        (readerState.currentSegmentIndex - 1).clamp(
          0,
          readerState.segments.length - 1,
        ),
      );
    }
  }

  Future<void> _handleNextSegment(ReaderViewState readerState) async {
    if (readerState.segments.isEmpty) return;
    final PlaybackState playback = ref.read(narrationControllerProvider);
    if (_isNarrationSessionDriving(playback, readerState.book.id)) {
      await ref.read(narrationControllerProvider.notifier).nextSegment();
    } else {
      await _handleJumpToSegment(
        readerState,
        (readerState.currentSegmentIndex + 1).clamp(
          0,
          readerState.segments.length - 1,
        ),
      );
    }
  }

  Future<void> _handleStopNarration() async {
    await ref.read(narrationControllerProvider.notifier).stop();
    if (!mounted) return;
    ref
        .read(readerControllerProvider(widget.bookId).notifier)
        .setAutoScrollPausedByUser(false);
  }

  Future<void> _handleSwitchMode(
    ReaderViewState readerState,
    ReaderViewMode mode,
  ) async {
    if (readerState.viewMode == mode) return;
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    }
    final ReaderController controller = ref.read(
      readerControllerProvider(widget.bookId).notifier,
    );
    final PlaybackState playback = ref.read(narrationControllerProvider);
    if (mode == ReaderViewMode.pdfPage &&
        _isNarrationSessionDriving(playback, readerState.book.id)) {
      controller.syncPositionFromNarration(playback.currentIndex);
    }
    controller.setViewMode(mode);

    final ReaderViewState? updated = ref
        .read(readerControllerProvider(widget.bookId))
        .valueOrNull;
    if (updated == null) return;

    if (mode == ReaderViewMode.text) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_jumpToSegmentInList(updated.currentSegmentIndex));
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_syncPdfToPage(updated.currentPage));
      });
    }
  }

  Future<void> _handleQuickToggleBookmark(
    TextSegment segment, {
    bool showFeedback = true,
  }) async {
    HapticFeedback.selectionClick();
    final bool added = await ref
        .read(readerControllerProvider(widget.bookId).notifier)
        .toggleBookmarkForSegment(segment);

    if (!mounted || !showFeedback) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          added
              ? 'Bookmark disimpan (Hal. ${segment.pageNumber ?? 1})'
              : 'Bookmark dihapus',
        ),
        duration: const Duration(seconds: 2),
        action: SnackBarAction(
          label: 'Daftar',
          onPressed: () {
            final ReaderViewState? latest = ref
                .read(readerControllerProvider(widget.bookId))
                .valueOrNull;
            if (latest != null && mounted) {
              _openBookmarkSheet(latest);
            }
          },
        ),
      ),
    );
  }

  void _openBookmarkSheet(ReaderViewState readerState) {
    if (readerState.isImageOnlyScan) {
      _showScanBookmarkUnavailableNotice();
      return;
    }
    BookmarkSheet.show(
      context,
      bookId: widget.bookId,
      onJumpToBookmark: (Bookmark bookmark) {
        final ReaderViewState? latest = ref
            .read(readerControllerProvider(widget.bookId))
            .valueOrNull;
        if (latest == null) return;
        final int targetIndex = latest.findSegmentIndexForBookmark(bookmark);
        unawaited(_handleJumpToSegment(latest, targetIndex));
      },
    );
  }

  void _showScanBookmarkUnavailableNotice() {
    if (!mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      const SnackBar(
        content: Text(
          'Bookmark paragraf membutuhkan teks yang dapat diekstrak (tidak tersedia pada PDF scan).',
        ),
        duration: Duration(seconds: 3),
      ),
    );
  }

  Future<void> _handleOcrBatchFlushed() async {
    if (!mounted) return;
    final ReaderViewState? before = ref
        .read(readerControllerProvider(widget.bookId))
        .valueOrNull;
    final bool hadZeroSegments = before?.segments.isEmpty ?? true;

    final ReaderViewState? refreshed = await ref
        .read(readerControllerProvider(widget.bookId).notifier)
        .refreshFromOcrFlush();
    if (!mounted || refreshed == null || refreshed.segments.isEmpty) return;

    final NarrationController narrationCtrl = ref.read(
      narrationControllerProvider.notifier,
    );
    final PlaybackState playback = ref.read(narrationControllerProvider);
    if (playback.book?.id == refreshed.book.id && !hadZeroSegments) {
      narrationCtrl.appendSegmentsIfActive(refreshed.book, refreshed.segments);
    } else if (hadZeroSegments &&
        !(playback.isPlaying || playback.isPaused)) {
      unawaited(
        narrationCtrl.loadBook(
          refreshed.book,
          refreshed.segments,
          initialIndex: refreshed.currentSegmentIndex,
          autoPlay: false,
        ),
      );
    }
  }

  Future<void> _handleRunOcr(ReaderViewState readerState) async {
    if (!mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();

    final OcrJobState activeJob = ref.read(ocrJobControllerProvider);
    if (activeJob.isActive && activeJob.bookId != readerState.book.id) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'OCR untuk buku lain sedang berjalan. Tunggu selesai atau jeda dulu.',
          ),
          duration: Duration(seconds: 3),
        ),
      );
      return;
    }

    final bool wasImageOnlyScan = readerState.isImageOnlyScan;
    final PdfOcrResult? result = await OcrProgressDialog.showAndRun(
      context,
      ref,
      book: readerState.book,
    );
    if (!mounted) return;

    if (result == null) {
      final OcrJobState jobAfterDialog = ref.read(ocrJobControllerProvider);
      if (jobAfterDialog.isRunningFor(readerState.book.id) &&
          jobAfterDialog.isInBackground) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'OCR berjalan di latar belakang. Progres disimpan otomatis setiap 5 halaman.',
            ),
            duration: Duration(seconds: 3),
          ),
        );
      }
      return;
    }

    final ReaderViewState? refreshed = await ref
        .read(readerControllerProvider(widget.bookId).notifier)
        .refreshFromOcrFlush();
    if (!mounted || refreshed == null) return;

    if (wasImageOnlyScan && refreshed.segments.isNotEmpty) {
      ref
          .read(readerControllerProvider(widget.bookId).notifier)
          .setViewMode(ReaderViewMode.text);
    }

    if (refreshed.segments.isNotEmpty) {
      final NarrationController narrationCtrl = ref.read(
        narrationControllerProvider.notifier,
      );
      final PlaybackState playback = ref.read(narrationControllerProvider);
      if (playback.book?.id == refreshed.book.id && !wasImageOnlyScan) {
        narrationCtrl.appendSegmentsIfActive(
          refreshed.book,
          refreshed.segments,
        );
      } else {
        unawaited(
          narrationCtrl.loadBook(
            refreshed.book,
            refreshed.segments,
            initialIndex: refreshed.currentSegmentIndex,
            autoPlay: false,
          ),
        );
      }
    }

    final StringBuffer summary = StringBuffer(
      'OCR selesai: ${result.segmentCount} segmen diekstrak',
    );
    if (result.wasPartial) {
      summary.write(' (${result.processedPages}/${result.totalPages} hal.)');
    }
    if (result.footnoteCount > 0) {
      summary.write(' · ${result.footnoteCount} catatan kaki');
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(summary.toString()),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _handleResumeOcrInBackground(ReaderViewState readerState) async {
    if (!mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();

    final OcrJobState activeJob = ref.read(ocrJobControllerProvider);
    if (activeJob.isActive && activeJob.bookId != readerState.book.id) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'OCR untuk buku lain sedang berjalan. Tunggu selesai atau jeda dulu.',
          ),
          duration: Duration(seconds: 3),
        ),
      );
      return;
    }

    unawaited(
      ref
          .read(ocrJobControllerProvider.notifier)
          .startOrResumeOcr(readerState.book.id, startInBackground: true),
    );
    messenger.showSnackBar(
      const SnackBar(
        content: Text(
          'OCR berjalan di latar belakang. Progres disimpan otomatis setiap 5 halaman.',
        ),
        duration: Duration(seconds: 3),
      ),
    );
  }

  void _openTocSheet(
    ReaderViewState readerState, {
    required int activeSegmentIndex,
    required int displayedPage,
  }) {
    ChapterTocSheet.show(
      context,
      chapters: readerState.chapters,
      currentSegmentIndex: activeSegmentIndex,
      currentPage: displayedPage,
      totalPages: readerState.totalPages,
      onSelectChapter: (ChapterEntry chapter) {
        unawaited(_handleJumpToSegment(readerState, chapter.segmentIndex));
      },
      onJumpToPage: (int pageNumber) {
        unawaited(_handleJumpToPage(readerState, pageNumber));
      },
    );
  }

  Future<void> _openSpeedSheet(ReaderViewState readerState) async {
    if (readerState.segments.isEmpty) return;
    await _ensureBookLoadedInNarration(readerState);
    if (!mounted) return;
    await SpeedControlSheet.show(context);
  }

  Future<void> _openNowPlaying(ReaderViewState readerState) async {
    if (readerState.segments.isEmpty) return;
    await _ensureBookLoadedInNarration(readerState);
    await _persistProgressSilently();
    if (!mounted) return;
    await context.push('/now-playing');
  }

  Future<void> _handleBackPressed() async {
    await _persistProgressSilently();
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<ReaderViewState> readerAsync = ref.watch(
      readerControllerProvider(widget.bookId),
    );
    final UserSettings settings =
        ref.watch(settingsControllerProvider).valueOrNull ??
        UserSettings.defaults();
    final PlaybackState playback = ref.watch(narrationControllerProvider);
    final OcrJobState ocrJob = ref.watch(ocrJobControllerProvider);
    final ReaderColors readerColors = ReaderColors.forMode(
      settings.readerTheme,
    );

    // Live-refresh segments in place whenever background/foreground OCR flushes
    // a batch for this book.
    ref.listen<OcrJobState>(ocrJobControllerProvider, (
      OcrJobState? previous,
      OcrJobState next,
    ) {
      if (next.bookId == widget.bookId &&
          next.batchRevision != previous?.batchRevision) {
        unawaited(_handleOcrBatchFlushed());
      }
    });

    // React to narration segment changes, voice fallback notices & TTS errors.
    ref.listen<PlaybackState>(narrationControllerProvider, (
      PlaybackState? previous,
      PlaybackState next,
    ) {
      if (next.book?.id != widget.bookId) return;

      final ReaderViewState? currentReader = ref
          .read(readerControllerProvider(widget.bookId))
          .valueOrNull;
      if (currentReader == null) return;

      if (_isNarrationSessionDriving(next, widget.bookId) &&
          next.currentIndex != previous?.currentIndex) {
        ref
            .read(readerControllerProvider(widget.bookId).notifier)
            .syncPositionFromNarration(next.currentIndex);

        if (currentReader.viewMode == ReaderViewMode.text &&
            settings.autoScrollEnabled &&
            !currentReader.isAutoScrollPausedByUser) {
          unawaited(_animateToSegmentInList(next.currentIndex));
        } else if (currentReader.viewMode == ReaderViewMode.pdfPage) {
          final int? targetPage = next.currentSegment?.pageNumber;
          if (targetPage != null) {
            unawaited(_syncPdfToPage(targetPage));
          }
        }
      }

      if (next.status == PlaybackStatus.error &&
          next.errorMessage != null &&
          next.errorMessage != previous?.errorMessage &&
          mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(next.errorMessage!)),
        );
      }

      final String? fallbackNotice = next.voiceFallbackNotice;
      if (fallbackNotice == null) {
        _lastShownVoiceFallbackNotice = null;
      } else if (fallbackNotice != _lastShownVoiceFallbackNotice &&
          fallbackNotice != previous?.voiceFallbackNotice &&
          mounted) {
        _lastShownVoiceFallbackNotice = fallbackNotice;
        final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            content: Text(fallbackNotice),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    });

    final SystemUiOverlayStyle overlayStyle =
        readerColors.brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark;
    final ThemeData readerThemeData = _buildReaderThemeData(readerColors);

    return PopScope(
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) {
          unawaited(_persistProgressSilently());
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlayStyle.copyWith(
          statusBarColor: Colors.transparent,
        ),
        child: Theme(
          data: readerThemeData,
          child: readerAsync.when(
            loading: () => Scaffold(
              backgroundColor: readerColors.canvasBackground,
              body: const NarraLoadingView(message: 'Membuka buku...'),
            ),
            error: (Object error, StackTrace stackTrace) {
              final bool isNotFound = error is BookNotFoundException;
              return Scaffold(
                backgroundColor: readerColors.canvasBackground,
                appBar: AppBar(
                  backgroundColor: readerColors.canvasBackground,
                  foregroundColor: readerColors.primaryText,
                ),
                body: isNotFound
                    ? NarraErrorView(
                        icon: Icons.menu_book_outlined,
                        title: 'Buku tidak ditemukan',
                        message:
                            'Buku ini tidak ditemukan atau telah dihapus dari koleksi NARRA Anda.',
                        recoverySuggestion:
                            'Kembali ke koleksi untuk memilih atau mengimpor buku lain.',
                        retryLabel: 'Kembali ke Koleksi',
                        onRetry: () => context.go('/library'),
                      )
                    : NarraErrorView.fromUserFacingError(
                        ErrorMapper.toUserFacingError(error),
                        onRetry: () {
                          ref.invalidate(
                            readerControllerProvider(widget.bookId),
                          );
                        },
                      ),
              );
            },
            data: (ReaderViewState readerState) {
              _initializeSessionIfNeeded(readerState);
              return _buildReaderBody(
                context: context,
                readerState: readerState,
                settings: settings,
                playback: playback,
                ocrJob: ocrJob,
                readerColors: readerColors,
              );
            },
          ),
        ),
      ),
    );
  }

  ThemeData _buildReaderThemeData(ReaderColors readerColors) {
    final ThemeData base = readerColors.brightness == Brightness.dark
        ? AppTheme.darkTheme
        : AppTheme.lightTheme;
    final TextTheme textTheme = AppTypography.buildTextTheme(
      primaryColor: readerColors.primaryText,
      secondaryColor: readerColors.secondaryText,
    );
    return base.copyWith(
      scaffoldBackgroundColor: readerColors.canvasBackground,
      textTheme: textTheme,
      colorScheme: base.colorScheme.copyWith(
        primary: readerColors.accent,
        surface: readerColors.surfaceBackground,
        onSurface: readerColors.primaryText,
        onSurfaceVariant: readerColors.secondaryText,
        outline: readerColors.divider,
      ),
      extensions: <ThemeExtension<dynamic>>[readerColors],
    );
  }

  Widget _buildReaderBody({
    required BuildContext context,
    required ReaderViewState readerState,
    required UserSettings settings,
    required PlaybackState playback,
    required OcrJobState ocrJob,
    required ReaderColors readerColors,
  }) {
    final bool isActiveBookInNarration =
        playback.book?.id == readerState.book.id;
    final bool isNarrationDriving = _isNarrationSessionDriving(
      playback,
      readerState.book.id,
    );
    final int activeSegmentIndex = isNarrationDriving
        ? playback.currentIndex
        : readerState.currentSegmentIndex;
    final int displayedPage;
    if (readerState.viewMode == ReaderViewMode.text &&
        readerState.segments.isNotEmpty) {
      final int safeActiveIdx = activeSegmentIndex.clamp(
        0,
        readerState.segments.length - 1,
      );
      displayedPage =
          readerState.segments[safeActiveIdx].pageNumber ??
          readerState.currentPage;
    } else {
      displayedPage = readerState.currentPage;
    }
    final double displayedProgressPercent;
    if (readerState.segments.isEmpty) {
      displayedProgressPercent = readerState.progressPercent;
    } else if (readerState.segments.length == 1) {
      displayedProgressPercent = 1.0;
    } else {
      displayedProgressPercent =
          (activeSegmentIndex.clamp(0, readerState.segments.length - 1) /
                  (readerState.segments.length - 1))
              .clamp(0.0, 1.0);
    }
    final bool isSpeaking = isActiveBookInNarration && playback.isPlaying;
    final Set<String> bookmarkedIds = readerState.bookmarkedSegmentIds;

    final bool showResyncChip =
        readerState.viewMode == ReaderViewMode.text &&
        readerState.isAutoScrollPausedByUser &&
        isSpeaking &&
        settings.autoScrollEnabled;

    return Scaffold(
      backgroundColor: readerColors.canvasBackground,
      body: Stack(
        children: <Widget>[
          Column(
            children: <Widget>[
              // Collapsible top bar + mode switcher
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: readerState.isChromeVisible
                    ? _ReaderTopBar(
                        book: readerState.book,
                        title: readerState.book.title,
                        viewMode: readerState.viewMode,
                        isCurrentBookmarked:
                            readerState.isCurrentSegmentBookmarked,
                        bookmarksEnabled: !readerState.isImageOnlyScan,
                        bookmarkCount: readerState.bookmarks.length,
                        showPartialOcrStrip:
                            readerState.book.canResumeOcr &&
                            !ocrJob.isRunningFor(readerState.book.id) &&
                            !readerState.isImageOnlyScan,
                        readerColors: readerColors,
                        onBack: _handleBackPressed,
                        onSelectMode: (ReaderViewMode mode) {
                          unawaited(_handleSwitchMode(readerState, mode));
                        },
                        onResumeOcr: () {
                          unawaited(_handleRunOcr(readerState));
                        },
                        onOpenToc: () => _openTocSheet(
                          readerState,
                          activeSegmentIndex: activeSegmentIndex,
                          displayedPage: displayedPage,
                        ),
                        onOpenBookmarks: () => _openBookmarkSheet(readerState),
                        onQuickToggleBookmark: () {
                          if (readerState.isImageOnlyScan) {
                            _showScanBookmarkUnavailableNotice();
                            return;
                          }
                          final TextSegment? current =
                              readerState.currentSegment;
                          if (current != null) {
                            unawaited(_handleQuickToggleBookmark(current));
                          }
                        },
                        onOpenAppearance: () {
                          ReaderAppearanceSheet.show(context);
                        },
                      )
                    : SizedBox(
                        width: double.infinity,
                        height: MediaQuery.of(context).padding.top,
                      ),
              ),

              // In-app background OCR progress banner docked right below top bar
              OcrBackgroundBanner(
                readerColors: readerColors,
                currentReaderBookId: widget.bookId,
              ),

              // Main reading surface (Mode Teks or Mode Halaman PDF)
              Expanded(
                child: readerState.viewMode == ReaderViewMode.text
                    ? _buildTextModeView(
                        readerState: readerState,
                        settings: settings,
                        playback: playback,
                        ocrJob: ocrJob,
                        readerColors: readerColors,
                        isActiveBookInNarration: isActiveBookInNarration,
                        activeSegmentIndex: activeSegmentIndex,
                        isSpeaking: isSpeaking,
                        bookmarkedIds: bookmarkedIds,
                      )
                    : ReaderPdfView(
                        localPath: readerState.book.localPath,
                        controller: _pdfViewerController,
                        initialPageNumber: readerState.currentPage,
                        currentPage: readerState.currentPage,
                        totalPages: readerState.totalPages,
                        readerColors: readerColors,
                        isChromeVisible: readerState.isChromeVisible,
                        hasExtractableText: !readerState.isImageOnlyScan,
                        onViewerReady: () {
                          unawaited(_syncPdfToPage(readerState.currentPage));
                        },
                        onPageChanged: (int pageNumber) {
                          if (_isSyncingPdfPage) return;
                          ref
                              .read(
                                readerControllerProvider(
                                  widget.bookId,
                                ).notifier,
                              )
                              .updatePositionFromPdfPage(pageNumber);
                        },
                        onTapCanvas: () {
                          ref
                              .read(
                                readerControllerProvider(
                                  widget.bookId,
                                ).notifier,
                              )
                              .toggleChrome();
                        },
                        onSwitchToTextMode: () {
                          unawaited(
                            _handleSwitchMode(
                              readerState,
                              ReaderViewMode.text,
                            ),
                          );
                        },
                      ),
              ),

              // Collapsible bottom playback controls
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: readerState.isChromeVisible
                    ? ReaderControlsBar(
                        readerColors: readerColors,
                        currentSegmentIndex: activeSegmentIndex,
                        totalSegments: readerState.segments.length,
                        currentPage: displayedPage,
                        totalPages: readerState.totalPages,
                        progressPercent: displayedProgressPercent,
                        playbackState: playback,
                        isActiveBookInNarration: isActiveBookInNarration,
                        onSeekSegment: (int index) {
                          unawaited(_handleJumpToSegment(readerState, index));
                        },
                        onPrevious: () {
                          unawaited(_handlePreviousSegment(readerState));
                        },
                        onTogglePlayPause: () {
                          unawaited(_handleTogglePlayPause(readerState));
                        },
                        onNext: () {
                          unawaited(_handleNextSegment(readerState));
                        },
                        onStop: () {
                          unawaited(_handleStopNarration());
                        },
                        onOpenSpeedSheet: () {
                          unawaited(_openSpeedSheet(readerState));
                        },
                        onOpenNowPlaying: () {
                          unawaited(_openNowPlaying(readerState));
                        },
                        onRunOcr: readerState.isImageOnlyScan
                            ? () => unawaited(_handleRunOcr(readerState))
                            : null,
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),

          // Subtle unobtrusive button to restore controls when chrome is hidden
          if (!readerState.isChromeVisible)
            Positioned(
              top: MediaQuery.of(context).padding.top + 8,
              right: 12,
              child: Material(
                color: readerColors.surfaceBackground.withValues(alpha: 0.88),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: BorderSide(color: readerColors.divider),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () {
                    ref
                        .read(readerControllerProvider(widget.bookId).notifier)
                        .setChromeVisible(true);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.tune_rounded,
                          size: 16,
                          color: readerColors.primaryText,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Kontrol',
                          style: TextStyle(
                            fontFamily: AppTypography.uiFontFamily,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: readerColors.primaryText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Floating "Ikuti Narasi" chip when user manually scrolled away
          if (showResyncChip)
            Positioned(
              left: 0,
              right: 0,
              bottom: readerState.isChromeVisible ? 148 : 24,
              child: Center(
                child: Material(
                  elevation: 3,
                  color: readerColors.accent,
                  borderRadius: BorderRadius.circular(24),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(24),
                    onTap: () {
                      ref
                          .read(
                            readerControllerProvider(widget.bookId).notifier,
                          )
                          .setAutoScrollPausedByUser(false);
                      unawaited(_animateToSegmentInList(playback.currentIndex));
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.my_location_rounded,
                            size: 16,
                            color: readerColors.brightness == Brightness.dark
                                ? const Color(0xFF0E0D16)
                                : Colors.white,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Ikuti Narasi',
                            style: TextStyle(
                              fontFamily: AppTypography.uiFontFamily,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: readerColors.brightness == Brightness.dark
                                  ? const Color(0xFF0E0D16)
                                  : Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTextModeView({
    required ReaderViewState readerState,
    required UserSettings settings,
    required PlaybackState playback,
    required OcrJobState ocrJob,
    required ReaderColors readerColors,
    required bool isActiveBookInNarration,
    required int activeSegmentIndex,
    required bool isSpeaking,
    required Set<String> bookmarkedIds,
  }) {
    final List<TextSegment> segments = readerState.segments;
    if (segments.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: readerColors.accent.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.document_scanner_outlined,
                    size: 22,
                    color: readerColors.accent,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'PDF Hasil Scan (Tanpa Teks)',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AppTypography.uiFontFamily,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: readerColors.primaryText,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Dokumen ini adalah PDF hasil scan (gambar) tanpa lapisan teks. Watermark berulang telah disaring secara otomatis. Ekstrak teks dengan OCR offline untuk TTS, atau baca di Mode Halaman PDF.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AppTypography.uiFontFamily,
                    fontSize: 13,
                    height: 1.4,
                    color: readerColors.secondaryText,
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(48, 44),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                    ),
                    onPressed: () {
                      unawaited(_handleRunOcr(readerState));
                    },
                    icon: const Icon(Icons.document_scanner_rounded, size: 18),
                    label: const Text('Ekstrak Teks (OCR Offline)'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 44),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                    ),
                    onPressed: () {
                      unawaited(
                        _handleSwitchMode(readerState, ReaderViewMode.pdfPage),
                      );
                    },
                    icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                    label: const Text('Buka Mode Halaman PDF'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final bool showPartialFooter = readerState.book.isOcrPartial;

    return NotificationListener<UserScrollNotification>(
      onNotification: (UserScrollNotification notification) {
        if (notification.direction != ScrollDirection.idle &&
            isSpeaking &&
            settings.autoScrollEnabled &&
            !readerState.isAutoScrollPausedByUser) {
          ref
              .read(readerControllerProvider(widget.bookId).notifier)
              .setAutoScrollPausedByUser(true);
        }
        return false;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () {
          ref
              .read(readerControllerProvider(widget.bookId).notifier)
              .toggleChrome();
        },
        child: ListViewObserver(
          controller: _observerController,
          onObserve: (ListViewObserveModel result) {
            if (_isProgrammaticScroll) return;
            if (_isNarrationSessionDriving(playback, readerState.book.id)) {
              return;
            }

            final int? firstVisibleIndex = result.firstChild?.index;
            if (firstVisibleIndex != null &&
                firstVisibleIndex < segments.length) {
              ref
                  .read(readerControllerProvider(widget.bookId).notifier)
                  .updatePositionFromScroll(firstVisibleIndex);
            }
          },
          child: ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.only(top: 12, bottom: 96),
            itemCount: segments.length + (showPartialFooter ? 1 : 0),
            itemBuilder: (BuildContext context, int index) {
              if (index >= segments.length) {
                return _PartialOcrEndFooter(
                  book: readerState.book,
                  ocrJob: ocrJob,
                  readerColors: readerColors,
                  onResumeForeground: () {
                    unawaited(_handleRunOcr(readerState));
                  },
                  onResumeBackground: () {
                    unawaited(_handleResumeOcrInBackground(readerState));
                  },
                );
              }
              final TextSegment segment = segments[index];
              final bool isActive = index == activeSegmentIndex;
              final bool showPageDivider =
                  segment.pageNumber != null &&
                  (index == 0 ||
                      segments[index - 1].pageNumber != segment.pageNumber);

              final bool isNarrationDriving = _isNarrationSessionDriving(
                playback,
                readerState.book.id,
              );
              final int? wordStart =
                  isActive && isNarrationDriving
                      ? playback.activeWordStart
                      : null;
              final int? wordEnd =
                  isActive && isNarrationDriving
                      ? playback.activeWordEnd
                      : null;

              return ReaderSegmentTile(
                segment: segment,
                readerColors: readerColors,
                fontSize: settings.fontSize,
                isActive: isActive,
                isSpeaking: isActive && isSpeaking,
                isBookmarked: bookmarkedIds.contains(segment.id),
                showPageDivider: showPageDivider,
                activeWordStart: wordStart,
                activeWordEnd: wordEnd,
                onTap: () {
                  unawaited(_handleSegmentTap(readerState, index));
                },
                onLongPress: () {
                  unawaited(_handleQuickToggleBookmark(segment));
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ReaderTopBar extends StatelessWidget {
  const _ReaderTopBar({
    required this.book,
    required this.title,
    required this.viewMode,
    required this.isCurrentBookmarked,
    required this.bookmarksEnabled,
    required this.bookmarkCount,
    required this.showPartialOcrStrip,
    required this.readerColors,
    required this.onBack,
    required this.onSelectMode,
    required this.onResumeOcr,
    required this.onOpenToc,
    required this.onOpenBookmarks,
    required this.onQuickToggleBookmark,
    required this.onOpenAppearance,
  });

  final Book book;
  final String title;
  final ReaderViewMode viewMode;
  final bool isCurrentBookmarked;
  final bool bookmarksEnabled;
  final int bookmarkCount;
  final bool showPartialOcrStrip;
  final ReaderColors readerColors;
  final VoidCallback onBack;
  final ValueChanged<ReaderViewMode> onSelectMode;
  final VoidCallback onResumeOcr;
  final VoidCallback onOpenToc;
  final VoidCallback onOpenBookmarks;
  final VoidCallback onQuickToggleBookmark;
  final VoidCallback onOpenAppearance;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: readerColors.surfaceBackground,
        border: Border(
          bottom: BorderSide(color: readerColors.divider, width: 1),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            // Row 1: Back, book title, TOC, Bookmark, Appearance
            SizedBox(
              height: 52,
              child: Row(
                children: <Widget>[
                  IconButton(
                    tooltip: 'Kembali',
                    onPressed: onBack,
                    color: readerColors.primaryText,
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppTypography.uiFontFamily,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: readerColors.primaryText,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Daftar Isi & Halaman',
                    onPressed: onOpenToc,
                    color: readerColors.primaryText,
                    icon: const Icon(Icons.toc_rounded),
                  ),
                  GestureDetector(
                    onLongPress: onQuickToggleBookmark,
                    child: IconButton(
                      tooltip: bookmarksEnabled
                          ? 'Bookmark (tahan untuk tandai cepat)'
                          : 'Bookmark tidak tersedia pada PDF scan',
                      onPressed: onOpenBookmarks,
                      color: !bookmarksEnabled
                          ? readerColors.secondaryText.withValues(alpha: 0.45)
                          : (isCurrentBookmarked
                                ? readerColors.accent
                                : readerColors.primaryText),
                      icon: Badge(
                        isLabelVisible: bookmarksEnabled && bookmarkCount > 0,
                        label: Text('$bookmarkCount'),
                        backgroundColor: readerColors.accent,
                        textColor: readerColors.brightness == Brightness.dark
                            ? const Color(0xFF0E0D16)
                            : Colors.white,
                        child: Icon(
                          isCurrentBookmarked
                              ? Icons.bookmark_rounded
                              : Icons.bookmark_border_rounded,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Tampilan & Ukuran Huruf',
                    onPressed: onOpenAppearance,
                    color: readerColors.primaryText,
                    icon: const Icon(Icons.text_fields_rounded),
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),

            // Row 2: Clean dual-mode segmented toggle (Mode Teks | Halaman PDF)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: readerColors.canvasBackground,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: readerColors.divider),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: _ModeTabButton(
                        icon: Icons.subject_rounded,
                        label: 'Mode Teks',
                        selected: viewMode == ReaderViewMode.text,
                        readerColors: readerColors,
                        onTap: () => onSelectMode(ReaderViewMode.text),
                      ),
                    ),
                    Expanded(
                      child: _ModeTabButton(
                        icon: Icons.picture_as_pdf_outlined,
                        label: 'Halaman PDF',
                        selected: viewMode == ReaderViewMode.pdfPage,
                        readerColors: readerColors,
                        onTap: () => onSelectMode(ReaderViewMode.pdfPage),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Slim partial-OCR status strip with resume action (360px safe)
            if (showPartialOcrStrip)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: PdfScanBadge.forBook(book),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: onResumeOcr,
                      style: TextButton.styleFrom(
                        foregroundColor: readerColors.accent,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        minimumSize: const Size(44, 34),
                      ),
                      icon: const Icon(
                        Icons.document_scanner_outlined,
                        size: 15,
                      ),
                      label: const Text(
                        'Lanjutkan OCR',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PartialOcrEndFooter extends StatelessWidget {
  const _PartialOcrEndFooter({
    required this.book,
    required this.ocrJob,
    required this.readerColors,
    required this.onResumeForeground,
    required this.onResumeBackground,
  });

  final Book book;
  final OcrJobState ocrJob;
  final ReaderColors readerColors;
  final VoidCallback onResumeForeground;
  final VoidCallback onResumeBackground;

  @override
  Widget build(BuildContext context) {
    final bool isRunning = ocrJob.isRunningFor(book.id);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: readerColors.surfaceBackground,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: readerColors.divider),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.document_scanner_outlined,
                  size: 18,
                  color: readerColors.accent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isRunning
                        ? 'OCR sedang berjalan · ${ocrJob.processedPages}/${ocrJob.totalPages} hal (${ocrJob.percent}%)'
                        : 'Baru diekstrak ${book.ocrCompletedPages} / ${book.pageCount} halaman (${book.ocrProgressPercent}%)',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppTypography.uiFontFamily,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: readerColors.primaryText,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (isRunning) ...<Widget>[
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: ocrJob.totalPages > 0 ? ocrJob.fraction : null,
                  minHeight: 4,
                  backgroundColor: readerColors.divider,
                  color: readerColors.accent,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                ocrJob.isStopping
                    ? 'Menyimpan halaman terakhir...'
                    : 'Halaman baru akan muncul otomatis setiap 5 halaman.',
                style: TextStyle(
                  fontFamily: AppTypography.uiFontFamily,
                  fontSize: 12,
                  color: readerColors.secondaryText,
                ),
              ),
            ] else ...<Widget>[
              Text(
                'Lanjutkan OCR offline untuk mengekstrak sisa halaman tanpa mengulang dari awal.',
                style: TextStyle(
                  fontFamily: AppTypography.uiFontFamily,
                  fontSize: 12.5,
                  height: 1.4,
                  color: readerColors.secondaryText,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 42),
                ),
                onPressed: onResumeForeground,
                icon: const Icon(Icons.document_scanner_rounded, size: 17),
                label: const Text(
                  'Lanjutkan OCR',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 42),
                ),
                onPressed: onResumeBackground,
                icon: const Icon(Icons.play_for_work_rounded, size: 18),
                label: const Text(
                  'Lanjutkan di Latar Belakang',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ModeTabButton extends StatelessWidget {
  const _ModeTabButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.readerColors,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final ReaderColors readerColors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color foreground = selected
        ? (readerColors.brightness == Brightness.dark
              ? const Color(0xFF0E0D16)
              : Colors.white)
        : readerColors.secondaryText;

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? readerColors.accent : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(icon, size: 16, color: foreground),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppTypography.uiFontFamily,
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
