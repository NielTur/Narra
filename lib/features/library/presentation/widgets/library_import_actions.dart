import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:narra/core/errors/error_mapper.dart';
import 'package:narra/features/library/data/pdf_import_service.dart';
import 'package:narra/features/library/data/pdf_ocr_service.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';
import 'package:narra/features/library/presentation/library_controller.dart';
import 'package:narra/features/library/presentation/ocr_job_controller.dart';
import 'package:narra/features/library/presentation/widgets/ocr_progress_dialog.dart';

enum _ScanImportAction { close, openPdfMode, runOcr }

/// Shared UI flows for importing a PDF and removing a book from NARRA's library.
abstract final class LibraryImportActions {
  /// Triggers the PDF picker + local import flow, presenting user-friendly
  /// feedback on completion (including clear scan/watermark guidance) or
  /// actionable recovery guidance on error.
  static Future<void> importPdf(BuildContext context, WidgetRef ref) async {
    if (ref.read(importProgressProvider) != null) return;

    try {
      final PdfImportResult? result = await ref
          .read(libraryControllerProvider.notifier)
          .importPdfWithDetails();

      if (result == null || !context.mounted) return;

      final Book imported = result.book;
      if (result.isImageOnlyScan) {
        final _ScanImportAction? action = await _showImageOnlyScanDialog(
          context,
          book: imported,
          removedRepeatedWatermark: result.removedRepeatedWatermark,
        );
        if (!context.mounted) return;
        if (action == _ScanImportAction.openPdfMode) {
          context.push('/reader/${imported.id}');
        } else if (action == _ScanImportAction.runOcr) {
          final OcrJobState activeJob = ref.read(ocrJobControllerProvider);
          if (activeJob.isActive && activeJob.bookId != imported.id) {
            _showConcurrentOcrSnackBar(context, activeJob);
            return;
          }
          final PdfOcrResult? ocrResult = await OcrProgressDialog.showAndRun(
            context,
            ref,
            book: imported,
          );
          if (!context.mounted) return;
          if (ocrResult != null) {
            _showOcrSuccessSnackBar(context, ocrResult);
            context.push('/reader/${imported.id}');
          } else {
            final OcrJobState postJob = ref.read(ocrJobControllerProvider);
            if (postJob.isRunningFor(imported.id) && postJob.isInBackground) {
              _showBackgroundOcrStartedSnackBar(context);
            }
          }
        }
        return;
      }

      final String message = result.removedRepeatedWatermark
          ? '"${imported.title}" ditambahkan ke koleksi (watermark berulang disaring).'
          : '"${imported.title}" berhasil ditambahkan ke koleksi.';

      final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(message),
          action: SnackBarAction(
            label: 'Buka',
            onPressed: () {
              if (context.mounted) {
                context.push('/reader/${imported.id}');
              }
            },
          ),
        ),
      );
    } catch (error) {
      if (!context.mounted) return;
      final UserFacingError mapped = ErrorMapper.toUserFacingError(error);
      await _showImportErrorDialog(context, ref, mapped);
    }
  }

  /// Displays an explicit confirmation dialog explaining that removing a book
  /// from NARRA Library NEVER deletes the user's original external PDF file.
  static Future<void> confirmAndDeleteBook(
    BuildContext context,
    WidgetRef ref,
    BookWithProgress item,
  ) async {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;

    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: colors.outline),
          ),
          title: const Text('Hapus dari Koleksi NARRA?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Buku "${item.book.title}" beserta progres membaca dan bookmark di dalam NARRA akan dihapus.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: colors.primary.withValues(alpha: 0.28),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.shield_outlined,
                      size: 18,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'File PDF asli di penyimpanan perangkat Anda TIDAK akan dihapus.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
                minimumSize: const Size(48, 44),
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Hapus dari Koleksi'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !context.mounted) return;

    try {
      await ref
          .read(libraryControllerProvider.notifier)
          .deleteBook(item.book.id);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              '"${item.book.title}" dihapus dari koleksi NARRA. File PDF asli tetap aman.',
            ),
          ),
        );
    } catch (error) {
      if (!context.mounted) return;
      final UserFacingError mapped = ErrorMapper.toUserFacingError(error);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(mapped.fullDescription)));
    }
  }

  /// Displays a non-blocking soft warning SnackBar when importing large PDFs.
  static void showSoftWarningSnackBar(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          content: Row(
            children: <Widget>[
              Icon(
                Icons.info_outline_rounded,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(message)),
            ],
          ),
        ),
      );
  }

  static Future<void> _showImportErrorDialog(
    BuildContext context,
    WidgetRef ref,
    UserFacingError error,
  ) async {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;

    final bool? retry = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: colors.outline),
          ),
          icon: Icon(
            Icons.error_outline_rounded,
            color: colors.error,
            size: 32,
          ),
          title: Text(error.title, textAlign: TextAlign.center),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                error.message,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurface,
                ),
              ),
              if (error.recoverySuggestion.trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 10),
                Text(
                  error.recoverySuggestion,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Tutup'),
            ),
            if (error.isRetryable)
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Coba Lagi'),
              ),
          ],
        );
      },
    );

    if (retry == true && context.mounted) {
      await importPdf(context, ref);
    }
  }

  /// Runs or resumes on-demand offline OCR for an existing scanned [book] from
  /// Library or Home, guarding against concurrent OCR jobs on another book and
  /// surfacing a concise notice when moved to background.
  static Future<void> runOcrForBook(
    BuildContext context,
    WidgetRef ref,
    Book book,
  ) async {
    final OcrJobState activeJob = ref.read(ocrJobControllerProvider);
    if (activeJob.isActive && activeJob.bookId != book.id) {
      _showConcurrentOcrSnackBar(context, activeJob);
      return;
    }

    final PdfOcrResult? ocrResult = await OcrProgressDialog.showAndRun(
      context,
      ref,
      book: book,
    );
    if (!context.mounted) return;
    if (ocrResult != null) {
      _showOcrSuccessSnackBar(context, ocrResult, includeOpenAction: true);
      return;
    }

    final OcrJobState postJob = ref.read(ocrJobControllerProvider);
    if (postJob.isRunningFor(book.id) && postJob.isInBackground) {
      _showBackgroundOcrStartedSnackBar(context);
    }
  }

  static void _showConcurrentOcrSnackBar(
    BuildContext context,
    OcrJobState activeJob,
  ) {
    final String runningTitle = activeJob.bookTitle ?? 'buku lain';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'OCR sedang berjalan untuk "$runningTitle". Tunggu selesai atau jeda terlebih dahulu.',
          ),
        ),
      );
  }

  static void _showBackgroundOcrStartedSnackBar(BuildContext context) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text(
            'OCR berjalan di latar belakang. Progres disimpan otomatis setiap 5 halaman.',
          ),
        ),
      );
  }

  static void _showOcrSuccessSnackBar(
    BuildContext context,
    PdfOcrResult result, {
    bool includeOpenAction = false,
  }) {
    final StringBuffer buffer = StringBuffer(
      result.wasPartial
          ? 'OCR parsial (${result.processedPages}/${result.totalPages} hlm): ${result.segmentCount} segmen disimpan.'
          : 'OCR selesai: ${result.segmentCount} segmen berhasil diekstrak.',
    );
    if (result.footnoteCount > 0) {
      buffer.write(' (${result.footnoteCount} catatan kaki terdeteksi)');
    }
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(buffer.toString()),
        action: includeOpenAction
            ? SnackBarAction(
                label: 'Buka',
                onPressed: () {
                  if (context.mounted) {
                    context.push('/reader/${result.book.id}');
                  }
                },
              )
            : null,
      ),
    );
  }

  static Future<_ScanImportAction?> _showImageOnlyScanDialog(
    BuildContext context, {
    required Book book,
    required bool removedRepeatedWatermark,
  }) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;

    final String detectionMessage = removedRepeatedWatermark
        ? 'PDF "${book.title}" terdeteksi sebagai hasil scan tanpa lapisan teks asli (watermark berulang telah disaring secara otomatis).'
        : 'PDF "${book.title}" terdeteksi sebagai hasil scan tanpa lapisan teks asli.';

    return showDialog<_ScanImportAction>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 24,
          ),
          backgroundColor: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: colors.outline),
          ),
          icon: Icon(
            Icons.document_scanner_outlined,
            color: colors.primary,
            size: 32,
          ),
          title: const Text(
            'PDF Hasil Scan Disimpan',
            textAlign: TextAlign.center,
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  detectionMessage,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurface,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colors.primary.withValues(alpha: 0.28),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        Icons.offline_bolt_outlined,
                        size: 18,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Anda dapat mengekstrak teksnya sekarang secara offline di perangkat (OCR) agar bisa dibacakan TTS, atau langsung membacanya di Mode Halaman PDF.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => Navigator.of(
                      dialogContext,
                    ).pop(_ScanImportAction.runOcr),
                    icon: const Icon(Icons.document_scanner_outlined, size: 18),
                    label: const Text(
                      'Ekstrak Teks (OCR Offline)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.of(
                      dialogContext,
                    ).pop(_ScanImportAction.openPdfMode),
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                    label: const Text(
                      'Buka Mode Halaman PDF',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(
                dialogContext,
              ).pop(_ScanImportAction.close),
              child: const Text('Tutup'),
            ),
          ],
        );
      },
    );
  }
}
