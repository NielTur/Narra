import 'package:flutter/material.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';
import 'package:narra/features/library/presentation/widgets/pdf_scan_badge.dart';
import 'package:narra/shared/widgets/book_cover_widget.dart';

/// Menu actions available for each book entry in Library.
enum BookCardAction { read, listen, extractOcr, remove }

/// Clean, editorial list item displaying cover, metadata, progress bar, and
/// contextual actions for a book in the Library.
class BookListTile extends StatelessWidget {
  const BookListTile({
    super.key,
    required this.item,
    required this.onTap,
    required this.onListen,
    required this.onRemove,
    this.onExtractOcr,
  });

  final BookWithProgress item;
  final VoidCallback onTap;
  final VoidCallback onListen;
  final VoidCallback onRemove;
  final VoidCallback? onExtractOcr;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final Book book = item.book;
    final int percent = item.progressPercentageInt;
    final bool isImageOnly = item.isImageOnlyScan;
    final bool isEffectiveScan = book.isEffectiveScan;
    final bool canResumeOcr = book.canResumeOcr && onExtractOcr != null;
    final String ocrActionLabel = book.isOcrPartial
        ? 'Lanjutkan OCR (${book.ocrProgressPercent}%)'
        : 'Ekstrak OCR';

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              BookCoverWidget(
                title: book.title,
                author: book.author,
                coverPath: book.coverPath,
                width: 58,
                height: 84,
                borderRadius: 10,
                showTypography: false,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            book.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        SizedBox(
                          width: 36,
                          height: 36,
                          child: PopupMenuButton<BookCardAction>(
                            tooltip: 'Opsi buku',
                            padding: EdgeInsets.zero,
                            icon: Icon(
                              Icons.more_vert_rounded,
                              size: 20,
                              color: colors.onSurfaceVariant,
                            ),
                            onSelected: (BookCardAction action) {
                              switch (action) {
                                case BookCardAction.read:
                                  onTap();
                                case BookCardAction.listen:
                                  onListen();
                                case BookCardAction.extractOcr:
                                  onExtractOcr?.call();
                                case BookCardAction.remove:
                                  onRemove();
                              }
                            },
                            itemBuilder: (BuildContext context) =>
                                <PopupMenuEntry<BookCardAction>>[
                                  PopupMenuItem<BookCardAction>(
                                    value: BookCardAction.read,
                                    child: ListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      leading: Icon(
                                        isImageOnly
                                            ? Icons.picture_as_pdf_outlined
                                            : Icons.menu_book_rounded,
                                      ),
                                      title: Text(
                                        isImageOnly ? 'Buka PDF' : 'Buka Reader',
                                      ),
                                    ),
                                  ),
                                  if (canResumeOcr)
                                    PopupMenuItem<BookCardAction>(
                                      value: BookCardAction.extractOcr,
                                      child: ListTile(
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        leading: const Icon(
                                          Icons.document_scanner_outlined,
                                        ),
                                        title: Text(ocrActionLabel),
                                      ),
                                    ),
                                  if (!isImageOnly)
                                    const PopupMenuItem<BookCardAction>(
                                      value: BookCardAction.listen,
                                      child: ListTile(
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        leading: Icon(Icons.headphones_rounded),
                                        title: Text('Dengarkan'),
                                      ),
                                    ),
                                  const PopupMenuDivider(),
                                  PopupMenuItem<BookCardAction>(
                                    value: BookCardAction.remove,
                                    child: ListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      leading: Icon(
                                        Icons.delete_outline_rounded,
                                        color: colors.error,
                                      ),
                                      title: Text(
                                        'Hapus dari Koleksi',
                                        style: TextStyle(color: colors.error),
                                      ),
                                    ),
                                  ),
                                ],
                          ),
                        ),
                      ],
                    ),
                    if (book.author != null &&
                        book.author!.trim().isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        book.author!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (isEffectiveScan) ...<Widget>[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          PdfScanBadge.forBook(book),
                          if (canResumeOcr)
                            InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: onExtractOcr,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: colors.outline,
                                    width: 1,
                                  ),
                                ),
                                child: Text(
                                  ocrActionLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSurface,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            '${book.pageCount} halaman',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          percent > 0 ? '$percent%' : 'Belum dibaca',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: percent > 0
                                ? colors.primary
                                : colors.onSurfaceVariant,
                            fontWeight: percent > 0
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: item.progressPercent,
                        minHeight: 4,
                        backgroundColor: colors.outlineVariant,
                        color: colors.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
