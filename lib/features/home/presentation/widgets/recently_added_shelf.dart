import 'package:flutter/material.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';
import 'package:narra/features/library/presentation/widgets/pdf_scan_badge.dart';
import 'package:narra/shared/widgets/book_cover_widget.dart';

/// Horizontal editorial shelf of recently imported books on Home.
class RecentlyAddedShelf extends StatelessWidget {
  const RecentlyAddedShelf({
    super.key,
    required this.books,
    required this.onOpenBook,
    required this.onOpenLibrary,
  });

  final List<BookWithProgress> books;
  final ValueChanged<BookWithProgress> onOpenBook;
  final VoidCallback onOpenLibrary;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final List<BookWithProgress> visibleBooks = books.take(10).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Baru Ditambahkan',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              TextButton(
                onPressed: onOpenLibrary,
                child: const Text('Buka Koleksi'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 244,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: visibleBooks.length,
            separatorBuilder: (BuildContext context, int index) =>
                const SizedBox(width: 14),
            itemBuilder: (BuildContext context, int index) {
              final BookWithProgress item = visibleBooks[index];
              final Book book = item.book;
              final int percent = item.progressPercentageInt;

              return SizedBox(
                width: 124,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onOpenBook(item),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: colors.outline, width: 1),
                        ),
                        child: Stack(
                          children: <Widget>[
                            BookCoverWidget(
                              title: book.title,
                              author: book.author,
                              coverPath: book.coverPath,
                              width: 122,
                              height: 168,
                              borderRadius: 11,
                            ),
                            if (book.isEffectiveScan)
                              Positioned(
                                top: 6,
                                left: 6,
                                right: 6,
                                child: Align(
                                  alignment: Alignment.topLeft,
                                  child: PdfScanBadge.forBook(
                                    book,
                                    onDarkOverlay: true,
                                    compact: true,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        book.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          height: 1.25,
                        ),
                      ),
                      const Spacer(),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: item.progressPercent,
                                minHeight: 3.5,
                                backgroundColor: colors.outlineVariant,
                                color: colors.primary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            percent > 0 ? '$percent%' : '${book.pageCount}h',
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
