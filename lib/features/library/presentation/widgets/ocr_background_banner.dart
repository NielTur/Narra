import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:narra/app/theme/app_theme.dart';
import 'package:narra/features/library/presentation/ocr_job_controller.dart';

/// Compact, overflow-safe in-app banner docked above `MiniPlayerBar` (in the
/// main shell) or inside `ReaderScreen` while an offline OCR job is running in
/// the background.
class OcrBackgroundBanner extends ConsumerWidget {
  const OcrBackgroundBanner({
    super.key,
    this.readerColors,
    this.currentReaderBookId,
  });

  /// Optional Reader theme tokens so the banner blends into Dark, Light, or
  /// Sepia Reader canvases.
  final ReaderColors? readerColors;

  /// When rendered inside `ReaderScreen`, suppresses navigating to the same
  /// book that is already open.
  final String? currentReaderBookId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final OcrJobState job = ref.watch(ocrJobControllerProvider);
    if (!job.isActive || !job.isInBackground) {
      return const SizedBox.shrink();
    }

    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final Color surfaceColor =
        readerColors?.surfaceBackground ?? colors.surface;
    final Color primaryTextColor =
        readerColors?.primaryText ?? colors.onSurface;
    final Color secondaryTextColor =
        readerColors?.secondaryText ?? colors.onSurfaceVariant;
    final Color accentColor = readerColors?.accent ?? colors.primary;
    final Color dividerColor = readerColors?.divider ?? colors.outlineVariant;

    final String titleText =
        'OCR: ${job.bookTitle ?? 'PDF'} · ${job.processedPages}/${job.totalPages} hal (${job.percent}%)';
    final String subtitleText = job.isStopping
        ? 'Menyimpan halaman terakhir...'
        : 'Ekstrak offline · Disimpan otomatis tiap 5 hal.';

    final bool canOpenBook =
        job.bookId != null && currentReaderBookId != job.bookId;

    return Material(
      color: surfaceColor,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          LinearProgressIndicator(
            value: job.totalPages > 0 ? job.fraction : null,
            minHeight: 2.5,
            backgroundColor: dividerColor,
            color: accentColor,
          ),
          InkWell(
            onTap: canOpenBook
                ? () => context.push('/reader/${job.bookId}')
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.document_scanner_outlined,
                      size: 17,
                      color: accentColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          titleText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: primaryTextColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          subtitleText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: secondaryTextColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Jeda & simpan OCR',
                    visualDensity: VisualDensity.compact,
                    onPressed: job.isStopping
                        ? null
                        : () => ref
                              .read(ocrJobControllerProvider.notifier)
                              .pauseAndSave(),
                    icon: Icon(
                      Icons.stop_circle_outlined,
                      size: 22,
                      color: job.isStopping ? secondaryTextColor : accentColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
