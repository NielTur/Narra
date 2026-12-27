import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:narra/app/theme/app_typography.dart';
import 'package:narra/features/reader/domain/bookmark.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/features/reader/presentation/reader_controller.dart';

/// Modal bottom sheet to bookmark the current segment, jump to existing
/// bookmarks, or delete bookmarks for the open book.
class BookmarkSheet extends ConsumerStatefulWidget {
  const BookmarkSheet({
    super.key,
    required this.bookId,
    required this.onJumpToBookmark,
  });

  final String bookId;
  final ValueChanged<Bookmark> onJumpToBookmark;

  static Future<void> show(
    BuildContext context, {
    required String bookId,
    required ValueChanged<Bookmark> onJumpToBookmark,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext context) {
        return BookmarkSheet(
          bookId: bookId,
          onJumpToBookmark: onJumpToBookmark,
        );
      },
    );
  }

  @override
  ConsumerState<BookmarkSheet> createState() => _BookmarkSheetState();
}

class _BookmarkSheetState extends ConsumerState<BookmarkSheet> {
  final TextEditingController _labelController = TextEditingController();
  bool _isSaving = false;

  @override
  void dispose() {
    _labelController.dispose();
    super.dispose();
  }

  Future<void> _handleSaveOrRemoveCurrent(ReaderViewState readerState) async {
    final TextSegment? current = readerState.currentSegment;
    if (current == null || _isSaving) return;

    setState(() => _isSaving = true);
    try {
      final ReaderController controller = ref.read(
        readerControllerProvider(widget.bookId).notifier,
      );
      if (readerState.isCurrentSegmentBookmarked) {
        await controller.toggleBookmarkForSegment(current);
      } else {
        await controller.addBookmarkForSegment(
          current,
          label: _labelController.text,
        );
        if (mounted) {
          _labelController.clear();
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<ReaderViewState> readerAsync = ref.watch(
      readerControllerProvider(widget.bookId),
    );
    final ReaderViewState? readerState = readerAsync.valueOrNull;

    if (readerState == null) {
      return const SizedBox(
        height: 180,
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final List<Bookmark> bookmarks = readerState.bookmarks;
    final bool isCurrentBookmarked = readerState.isCurrentSegmentBookmarked;
    final TextSegment? currentSegment = readerState.currentSegment;
    final DateFormat dateFormatter = DateFormat('d MMM, HH:mm');

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.62,
      minChildSize: 0.4,
      maxChildSize: 0.9,
      builder: (BuildContext context, ScrollController scrollController) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).viewInsets.bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 12, 10),
                  child: Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          'Bookmark',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary.withValues(
                            alpha: 0.14,
                          ),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${bookmarks.length}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Tutup',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),

                // Current position quick-bookmark card
                if (currentSegment != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: theme.colorScheme.outline),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Icon(
                                isCurrentBookmarked
                                    ? Icons.bookmark_rounded
                                    : Icons.bookmark_add_outlined,
                                size: 18,
                                color: theme.colorScheme.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Posisi saat ini · Hal. ${readerState.currentPage} (Segmen ${readerState.currentSegmentIndex + 1})',
                                  style: theme.textTheme.titleSmall,
                                ),
                              ),
                            ],
                          ),
                          if (!isCurrentBookmarked) ...<Widget>[
                            const SizedBox(height: 10),
                            TextField(
                              controller: _labelController,
                              maxLength: 60,
                              textInputAction: TextInputAction.done,
                              decoration: const InputDecoration(
                                hintText: 'Catatan singkat (opsional)',
                                counterText: '',
                                isDense: true,
                              ),
                              onSubmitted: (_) =>
                                  _handleSaveOrRemoveCurrent(readerState),
                            ),
                          ],
                          const SizedBox(height: 10),
                          if (isCurrentBookmarked)
                            OutlinedButton.icon(
                              onPressed: _isSaving
                                  ? null
                                  : () =>
                                      _handleSaveOrRemoveCurrent(readerState),
                              icon: const Icon(
                                Icons.bookmark_remove_outlined,
                                size: 18,
                              ),
                              label: const Text('Hapus Bookmark Posisi Ini'),
                            )
                          else
                            FilledButton.icon(
                              onPressed: _isSaving
                                  ? null
                                  : () =>
                                      _handleSaveOrRemoveCurrent(readerState),
                              icon: const Icon(
                                Icons.bookmark_add_rounded,
                                size: 18,
                              ),
                              label: const Text('Simpan Bookmark'),
                            ),
                        ],
                      ),
                    ),
                  ),

                const Divider(height: 1),

                // Saved bookmark list
                Expanded(
                  child: bookmarks.isEmpty
                      ? SingleChildScrollView(
                          controller: scrollController,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 20,
                          ),
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.bookmarks_outlined,
                                  size: 36,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  readerState.isImageOnlyScan
                                      ? 'Bookmark tidak tersedia'
                                      : 'Belum ada bookmark',
                                  style: theme.textTheme.titleMedium,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  readerState.isImageOnlyScan
                                      ? 'Bookmark paragraf membutuhkan teks yang dapat diekstrak dan belum didukung pada PDF scan.'
                                      : 'Tandai paragraf penting agar mudah ditemukan kembali kapan saja.',
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          controller: scrollController,
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                          itemCount: bookmarks.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (BuildContext context, int index) {
                            final Bookmark bookmark = bookmarks[index];
                            final bool isCurrent =
                                bookmark.segmentId == currentSegment?.id;
                            return _BookmarkListTile(
                              bookmark: bookmark,
                              isCurrent: isCurrent,
                              formattedDate: dateFormatter.format(
                                bookmark.createdAt.toLocal(),
                              ),
                              onTap: () {
                                Navigator.of(context).pop();
                                widget.onJumpToBookmark(bookmark);
                              },
                              onDelete: () {
                                ref
                                    .read(
                                      readerControllerProvider(
                                        widget.bookId,
                                      ).notifier,
                                    )
                                    .deleteBookmark(bookmark.id);
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _BookmarkListTile extends StatelessWidget {
  const _BookmarkListTile({
    required this.bookmark,
    required this.isCurrent,
    required this.formattedDate,
    required this.onTap,
    required this.onDelete,
  });

  final Bookmark bookmark;
  final bool isCurrent;
  final String formattedDate;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Material(
      color: isCurrent
          ? theme.colorScheme.primary.withValues(alpha: 0.1)
          : theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isCurrent
              ? theme.colorScheme.primary.withValues(alpha: 0.5)
              : theme.colorScheme.outline,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary.withValues(
                              alpha: 0.16,
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Hal. ${bookmark.pageNumber}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          formattedDate,
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                    if (bookmark.label != null &&
                        bookmark.label!.trim().isNotEmpty) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        bookmark.label!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                    ],
                    if (bookmark.excerpt != null &&
                        bookmark.excerpt!.trim().isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        bookmark.excerpt!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.readingBody(
                          fontSize: 13.5,
                          height: 1.45,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Hapus bookmark',
                onPressed: onDelete,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
