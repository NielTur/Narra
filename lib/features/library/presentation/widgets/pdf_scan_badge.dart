import 'package:flutter/material.dart';
import 'package:narra/features/library/domain/book.dart';

/// Compact, high-contrast badge identifying scanned PDFs and their offline OCR
/// completion status (0% unextracted, partial progress, or 100% complete).
class PdfScanBadge extends StatelessWidget {
  const PdfScanBadge({
    super.key,
    this.onDarkOverlay = false,
    this.label = 'PDF Scan',
    this.isComplete = false,
  });

  /// Builds a status-aware badge for [book]:
  /// - 0% OCR: `'PDF Scan · 0%'`
  /// - Partial OCR: `'OCR X/Y hal (Z%)'` (or `'OCR Z%'` when [compact] is true)
  /// - Complete OCR: `'OCR 100%'`
  factory PdfScanBadge.forBook(
    Book book, {
    Key? key,
    bool onDarkOverlay = false,
    bool compact = false,
  }) {
    if (book.isOcrComplete) {
      return PdfScanBadge(
        key: key,
        onDarkOverlay: onDarkOverlay,
        label: 'OCR 100%',
        isComplete: true,
      );
    }
    if (book.isOcrPartial) {
      final String partialLabel = compact
          ? 'OCR ${book.ocrProgressPercent}%'
          : 'OCR ${book.ocrCompletedPages}/${book.pageCount} hal (${book.ocrProgressPercent}%)';
      return PdfScanBadge(
        key: key,
        onDarkOverlay: onDarkOverlay,
        label: partialLabel,
      );
    }
    return PdfScanBadge(
      key: key,
      onDarkOverlay: onDarkOverlay,
      label: 'PDF Scan · 0%',
    );
  }

  /// When true, renders a translucent dark pill suitable for overlaying on top
  /// of book cover thumbnails.
  final bool onDarkOverlay;

  /// Badge text rendered inside the pill.
  final String label;

  /// When true, displays a completion check icon indicating 100% OCR coverage.
  final bool isComplete;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;

    final Color bgColor = onDarkOverlay
        ? Colors.black.withValues(alpha: 0.72)
        : colors.primary.withValues(alpha: 0.14);
    final Color borderColor = onDarkOverlay
        ? Colors.white.withValues(alpha: 0.22)
        : colors.primary.withValues(alpha: 0.35);
    final Color fgColor = onDarkOverlay ? Colors.white : colors.primary;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            isComplete
                ? Icons.check_circle_outline_rounded
                : Icons.picture_as_pdf_outlined,
            size: 12,
            color: fgColor,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: fgColor,
                fontWeight: FontWeight.w600,
                fontSize: 10.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
