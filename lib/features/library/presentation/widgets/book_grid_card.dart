import 'package:flutter/material.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';
import 'package:narra/features/library/presentation/widgets/book_list_tile.dart';
import 'package:narra/features/library/presentation/widgets/pdf_scan_badge.dart';
import 'package:narra/shared/widgets/book_cover_widget.dart';

/// Editorial grid card displaying cover, title, author, page count, and
/// reading progress for Library's grid mode.
class BookGridCard extends StatelessWidget {
  const BookGridCard({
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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  BookCoverWidget(
                    title: book.title,
                    author: book.author,
                    coverPath: book.coverPath,
                    borderRadius: 0,
                  ),
                  if (isEffectiveScan)
                    Positioned(
                      top: 6,
                      left: 6,
                      right: 44,
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: PdfScanBadge.forBook(
                          book,
                          onDarkOverlay: true,
                          compact: true,
                        ),
                      ),
                    ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Material(
                      color: Colors.black.withValues(alpha: 0.54),
                      shape: const CircleBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: SizedBox(
                        width: 34,
                        height: 34,
                        child: PopupMenuButton<BookCardAction>(
                          tooltip: 'Opsi buku',
                          padding: EdgeInsets.zero,
                          icon: const Icon(
                            Icons.more_vert_rounded,
                            size: 18,
                            color: Colors.white,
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
                    ),
                  ),
                  if (percent > 0)
                    Positioned(
                      left: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.68),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '$percent%',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    book.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  if (book.author != null &&
                      book.author!.trim().isNotEmpty) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(
                      book.author!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '${book.pageCount} hlm',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        percent > 0 ? '$percent%' : 'Baru',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: percent > 0
                              ? colors.primary
                              : colors.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: item.progressPercent,
                      minHeight: 3.5,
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
    );
  }
}
