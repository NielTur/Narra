import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/core/errors/error_mapper.dart';
import 'package:narra/features/library/data/pdf_ocr_service.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/presentation/ocr_job_controller.dart';

/// Non-dismissible progress dialog running 100% offline on-device OCR for a
/// scanned [Book], supporting clean cancellation, partial save-and-read, and
/// seamless handoff to in-app background execution.
class OcrProgressDialog extends ConsumerStatefulWidget {
  const OcrProgressDialog({
    super.key,
    required this.book,
  });

  final Book book;

  /// Opens [OcrProgressDialog], drives [ocrJobControllerProvider], and returns
  /// the resulting [PdfOcrResult] (or `null` if cancelled, moved to background,
  /// or failed).
  static Future<PdfOcrResult?> showAndRun(
    BuildContext context,
    WidgetRef ref, {
    required Book book,
  }) {
    return showDialog<PdfOcrResult?>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) => OcrProgressDialog(book: book),
    );
  }

  @override
  ConsumerState<OcrProgressDialog> createState() => _OcrProgressDialogState();
}

class _OcrProgressDialogState extends ConsumerState<OcrProgressDialog> {
  bool _movedToBackground = false;
  UserFacingError? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_startOcr());
      }
    });
  }

  Future<void> _startOcr() async {
    try {
      final PdfOcrResult? result = await ref
          .read(ocrJobControllerProvider.notifier)
          .startOrResumeOcr(widget.book.id);
      if (!mounted || _movedToBackground) return;
      Navigator.of(context).pop<PdfOcrResult?>(result);
    } catch (error) {
      if (!mounted || _movedToBackground) return;
      setState(() {
        _error = ErrorMapper.toUserFacingError(error);
      });
    }
  }

  void _onCancelPressed() {
    ref.read(ocrJobControllerProvider.notifier).cancelCurrent();
  }

  void _onSavePartialPressed() {
    ref.read(ocrJobControllerProvider.notifier).pauseAndSave();
  }

  void _onMoveToBackgroundPressed() {
    _movedToBackground = true;
    ref.read(ocrJobControllerProvider.notifier).moveToBackground();
    if (mounted) {
      Navigator.of(context).pop<PdfOcrResult?>(null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final UserFacingError? error = _error;

    if (error != null) {
      return AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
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
        content: SingleChildScrollView(
          child: Column(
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
        ),
        actions: <Widget>[
          FilledButton(
            onPressed: () {
              ref
                  .read(ocrJobControllerProvider.notifier)
                  .acknowledgeTerminalState();
              Navigator.of(context).pop<PdfOcrResult?>(null);
            },
            child: const Text('Tutup'),
          ),
        ],
      );
    }

    final OcrJobState job = ref.watch(ocrJobControllerProvider);
    final bool matchesThisBook = job.bookId == widget.book.id;
    final int processedPages = matchesThisBook
        ? job.processedPages
        : widget.book.ocrCompletedPages;
    final int totalPages = matchesThisBook && job.totalPages > 0
        ? job.totalPages
        : widget.book.pageCount;
    final double? fraction = totalPages > 0
        ? (processedPages / totalPages).clamp(0.0, 1.0).toDouble()
        : null;
    final int? percent = fraction != null ? (fraction * 100).round() : null;
    final bool isStopping = matchesThisBook && job.isStopping;
    final bool canSavePartial = !isStopping && processedPages >= 1;
    final String dialogTitle = widget.book.isOcrPartial
        ? 'Lanjutkan OCR Offline'
        : 'Ekstrak Teks (OCR Offline)';

    return PopScope(
      canPop: false,
      child: AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: colors.outline),
        ),
        title: Row(
          children: <Widget>[
            Icon(
              Icons.document_scanner_outlined,
              size: 22,
              color: colors.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                dialogTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                widget.book.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      totalPages > 0
                          ? 'Memindai teks (OCR) halaman $processedPages / $totalPages...'
                          : 'Menyiapkan pemindaian OCR...',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (percent != null) ...<Widget>[
                    const SizedBox(width: 8),
                    Text(
                      '$percent%',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: fraction,
                  minHeight: 6,
                  backgroundColor: colors.outlineVariant,
                  color: colors.primary,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: colors.primary.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.offline_bolt_outlined,
                      size: 16,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isStopping
                            ? 'Menyimpan halaman yang sudah dipindai...'
                            : 'Berjalan 100% offline selama aplikasi NARRA terbuka dan menyimpan otomatis setiap 5 halaman.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: isStopping ? null : _onMoveToBackgroundPressed,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 42),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                  icon: const Icon(Icons.open_in_new_off_rounded, size: 17),
                  label: const Text(
                    'Jalankan di Latar Belakang',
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
            onPressed: isStopping ? null : _onCancelPressed,
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(48, 42),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
            onPressed: canSavePartial ? _onSavePartialPressed : null,
            child: const Text(
              'Simpan & Baca',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
