import 'package:flutter/material.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';

/// Compact summary card showing collection counts and direct shortcuts to
/// open the full Library or import another PDF.
class LibrarySummaryCard extends StatelessWidget {
  const LibrarySummaryCard({
    super.key,
    required this.books,
    required this.isImporting,
    required this.onOpenLibrary,
    required this.onImportPdf,
  });

  final List<BookWithProgress> books;
  final bool isImporting;
  final VoidCallback onOpenLibrary;
  final VoidCallback onImportPdf;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;

    final int totalBooks = books.length;
    final int activeReads = books
        .where(
          (BookWithProgress b) => b.hasStartedReading && !b.isCompleted,
        )
        .length;
    final int totalPages = books.fold<int>(
      0,
      (int sum, BookWithProgress item) => sum + item.book.pageCount,
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.auto_stories_outlined,
                  size: 20,
                  color: colors.primary,
                ),
                const SizedBox(width: 8),
                Text('Ringkasan Koleksi', style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Expanded(
                  child: _SummaryStatTile(
                    value: '$totalBooks',
                    label: 'Buku PDF',
                  ),
                ),
                Container(
                  width: 1,
                  height: 32,
                  color: colors.outlineVariant,
                ),
                Expanded(
                  child: _SummaryStatTile(
                    value: '$activeReads',
                    label: 'Sedang Dibaca',
                  ),
                ),
                Container(
                  width: 1,
                  height: 32,
                  color: colors.outlineVariant,
                ),
                Expanded(
                  child: _SummaryStatTile(
                    value: '$totalPages',
                    label: 'Total Halaman',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onOpenLibrary,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                    ),
                    icon: const Icon(Icons.library_books_outlined, size: 18),
                    label: const Text(
                      'Buka Koleksi',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: isImporting ? null : onImportPdf,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                    ),
                    icon: const Icon(Icons.upload_file_rounded, size: 18),
                    label: const Text(
                      'Impor PDF',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SummaryStatTile extends StatelessWidget {
  const _SummaryStatTile({
    required this.value,
    required this.label,
  });

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          value,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          textAlign: TextAlign.center,
          style: theme.textTheme.labelSmall,
        ),
      ],
    );
  }
}
