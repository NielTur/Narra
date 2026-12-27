import 'package:flutter/material.dart';
import 'package:narra/features/reader/data/chapter_detector.dart';

/// Modal bottom sheet displaying heuristically detected chapters/sections and
/// a quick page jump control (always available even when a PDF has no detected
/// chapter headings, per PRD Section 10.2).
class ChapterTocSheet extends StatefulWidget {
  const ChapterTocSheet({
    super.key,
    required this.chapters,
    required this.currentSegmentIndex,
    required this.currentPage,
    required this.totalPages,
    required this.onSelectChapter,
    required this.onJumpToPage,
  });

  final List<ChapterEntry> chapters;
  final int currentSegmentIndex;
  final int currentPage;
  final int totalPages;
  final ValueChanged<ChapterEntry> onSelectChapter;
  final ValueChanged<int> onJumpToPage;

  static Future<void> show(
    BuildContext context, {
    required List<ChapterEntry> chapters,
    required int currentSegmentIndex,
    required int currentPage,
    required int totalPages,
    required ValueChanged<ChapterEntry> onSelectChapter,
    required ValueChanged<int> onJumpToPage,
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
        return ChapterTocSheet(
          chapters: chapters,
          currentSegmentIndex: currentSegmentIndex,
          currentPage: currentPage,
          totalPages: totalPages,
          onSelectChapter: onSelectChapter,
          onJumpToPage: onJumpToPage,
        );
      },
    );
  }

  @override
  State<ChapterTocSheet> createState() => _ChapterTocSheetState();
}

class _ChapterTocSheetState extends State<ChapterTocSheet> {
  late double _selectedPage;

  int get _safeTotalPages => widget.totalPages < 1 ? 1 : widget.totalPages;

  @override
  void initState() {
    super.initState();
    _selectedPage = widget.currentPage.clamp(1, _safeTotalPages).toDouble();
  }

  int _activeChapterIndex() {
    int active = -1;
    for (int i = 0; i < widget.chapters.length; i++) {
      if (widget.chapters[i].segmentIndex <= widget.currentSegmentIndex) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final int activeChapter = _activeChapterIndex();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: widget.chapters.isEmpty ? 0.44 : 0.62,
      minChildSize: 0.36,
      maxChildSize: 0.9,
      builder: (BuildContext context, ScrollController scrollController) {
        return SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 10),
                child: Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        'Daftar Isi',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                    if (widget.chapters.isNotEmpty) ...<Widget>[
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
                          '${widget.chapters.length} bagian',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    IconButton(
                      tooltip: 'Tutup',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),

              // Quick page jump control
              if (_safeTotalPages > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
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
                            Expanded(
                              child: Text(
                                'Lompat ke Halaman',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Hal. ${_selectedPage.round()} / $_safeTotalPages',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Slider(
                                value: _selectedPage,
                                min: 1,
                                max: _safeTotalPages.toDouble(),
                                divisions: _safeTotalPages - 1,
                                onChanged: (double value) {
                                  setState(() => _selectedPage = value);
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonal(
                              onPressed: () {
                                Navigator.of(context).pop();
                                widget.onJumpToPage(_selectedPage.round());
                              },
                              child: const Text('Buka'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

              const Divider(height: 1),

              Expanded(
                child: widget.chapters.isEmpty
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
                                Icons.menu_book_outlined,
                                size: 36,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Struktur bab tidak terdeteksi',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Tidak semua PDF memiliki judul bab standar. Anda tetap dapat berpindah cepat melalui navigasi halaman di atas.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        controller: scrollController,
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                        itemCount: widget.chapters.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 4),
                        itemBuilder: (BuildContext context, int index) {
                          final ChapterEntry chapter = widget.chapters[index];
                          final bool isActive = index == activeChapter;
                          return ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            tileColor: isActive
                                ? theme.colorScheme.primary.withValues(
                                    alpha: 0.12,
                                  )
                                : null,
                            leading: Icon(
                              isActive
                                  ? Icons.play_arrow_rounded
                                  : Icons.subdirectory_arrow_right_rounded,
                              size: 20,
                              color: isActive
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                            title: Text(
                              chapter.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                fontWeight: isActive
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: isActive
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.onSurface,
                              ),
                            ),
                            trailing: chapter.pageNumber != null
                                ? Text(
                                    'Hal. ${chapter.pageNumber}',
                                    style: theme.textTheme.labelMedium,
                                  )
                                : null,
                            onTap: () {
                              Navigator.of(context).pop();
                              widget.onSelectChapter(chapter);
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
