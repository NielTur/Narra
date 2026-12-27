import 'dart:io';

import 'package:flutter/material.dart';
import 'package:narra/app/theme/app_theme.dart';
import 'package:narra/app/theme/app_typography.dart';
import 'package:narra/shared/widgets/state_views.dart';
import 'package:pdfrx/pdfrx.dart';

/// Displays the actual PDF document via `pdfrx` synced to the current page,
/// with graceful fallback error UI if the local file is missing or unreadable.
class ReaderPdfView extends StatelessWidget {
  const ReaderPdfView({
    super.key,
    required this.localPath,
    required this.controller,
    required this.initialPageNumber,
    required this.currentPage,
    required this.totalPages,
    required this.readerColors,
    required this.isChromeVisible,
    required this.onPageChanged,
    required this.onViewerReady,
    required this.onTapCanvas,
    required this.onSwitchToTextMode,
    this.hasExtractableText = true,
  });

  final String localPath;
  final PdfViewerController controller;
  final int initialPageNumber;
  final int currentPage;
  final int totalPages;
  final ReaderColors readerColors;
  final bool isChromeVisible;
  final ValueChanged<int> onPageChanged;
  final VoidCallback onViewerReady;
  final VoidCallback onTapCanvas;
  final VoidCallback onSwitchToTextMode;
  final bool hasExtractableText;

  @override
  Widget build(BuildContext context) {
    final bool fileExists =
        localPath.trim().isNotEmpty && File(localPath).existsSync();

    if (!fileExists) {
      return ColoredBox(
        color: readerColors.canvasBackground,
        child: Center(
          child: SingleChildScrollView(
            child: NarraErrorView(
              icon: Icons.picture_as_pdf_outlined,
              title: 'File PDF tidak ditemukan',
              message:
                  'Salinan file PDF asli tidak tersedia di penyimpanan lokal NARRA.',
              recoverySuggestion: hasExtractableText
                  ? 'Anda tetap dapat membaca dan mendengarkan buku ini melalui Mode Teks.'
                  : 'Impor ulang file PDF ini dari perangkat Anda untuk membacanya kembali.',
              retryLabel: 'Buka Mode Teks',
              onRetry: hasExtractableText ? onSwitchToTextMode : null,
            ),
          ),
        ),
      );
    }

    final int safeTotal = totalPages < 1 ? 1 : totalPages;
    final int safeInitialPage = initialPageNumber.clamp(1, safeTotal);

    return Stack(
      children: <Widget>[
        PdfViewer.file(
          localPath,
          controller: controller,
          initialPageNumber: safeInitialPage,
          params: PdfViewerParams(
            margin: 10,
            backgroundColor: readerColors.canvasBackground,
            pageDropShadow: BoxShadow(
              color: Colors.black.withValues(
                alpha: readerColors.brightness == Brightness.dark ? 0.45 : 0.14,
              ),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
            onViewerReady: (PdfDocument doc, PdfViewerController ctrl) {
              onViewerReady();
            },
            onPageChanged: (int? pageNumber) {
              if (pageNumber != null && pageNumber >= 1) {
                onPageChanged(pageNumber);
              }
            },
            onGeneralTap: (
              BuildContext ctx,
              PdfViewerController ctrl,
              PdfViewerGeneralTapHandlerDetails details,
            ) {
              if (details.type == PdfViewerGeneralTapType.tap) {
                onTapCanvas();
              }
              return false;
            },
            loadingBannerBuilder: (
              BuildContext context,
              int bytesDownloaded,
              int? totalBytes,
            ) {
              return const NarraLoadingView(message: 'Memuat halaman PDF...');
            },
            errorBannerBuilder: (
              BuildContext context,
              Object error,
              StackTrace? stackTrace,
              PdfDocumentRef documentRef,
            ) {
              return NarraErrorView(
                icon: Icons.picture_as_pdf_outlined,
                title: 'Gagal memuat PDF',
                message: 'Halaman PDF tidak dapat dirender saat ini.',
                recoverySuggestion: hasExtractableText
                    ? 'Beralih ke Mode Teks untuk tetap membaca atau mendengarkan narasi.'
                    : 'Pastikan file PDF asli tidak rusak lalu impor ulang dari perangkat Anda.',
                retryLabel: 'Buka Mode Teks',
                onRetry: hasExtractableText ? onSwitchToTextMode : null,
              );
            },
          ),
        ),
        // Compact floating page pill for quick glance in PDF view
        Positioned(
          right: 16,
          bottom: 16,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 200),
            opacity: isChromeVisible ? 1.0 : 0.65,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: readerColors.surfaceBackground.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: readerColors.divider),
                ),
                child: Text(
                  'Hal. $currentPage / $safeTotal',
                  style: TextStyle(
                    fontFamily: AppTypography.uiFontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: readerColors.primaryText,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
