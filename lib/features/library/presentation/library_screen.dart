import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:narra/core/errors/error_mapper.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';
import 'package:narra/features/library/presentation/library_controller.dart';
import 'package:narra/features/library/presentation/widgets/book_grid_card.dart';
import 'package:narra/features/library/presentation/widgets/book_list_tile.dart';
import 'package:narra/features/library/presentation/widgets/import_progress_banner.dart';
import 'package:narra/features/library/presentation/widgets/library_import_actions.dart';
import 'package:narra/shared/widgets/state_views.dart';

/// Main Library screen displaying the user's imported PDF collection with
/// live search, list/grid layout toggle, non-blocking import progress, and
/// safe book removal.
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<List<BookWithProgress>> booksAsync = ref.watch(
      libraryControllerProvider,
    );
    final PdfImportProgress? importProgress = ref.watch(importProgressProvider);
    final String searchQuery = ref.watch(librarySearchQueryProvider);
    final LibraryViewMode viewMode = ref.watch(libraryViewModeProvider);
    final bool isImporting = importProgress != null;

    ref.listen<String?>(libraryImportWarningProvider, (
      String? previous,
      String? next,
    ) {
      if (next != null && next != previous && context.mounted) {
        LibraryImportActions.showSoftWarningSnackBar(context, next);
        ref.read(libraryImportWarningProvider.notifier).state = null;
      }
    });

    final int totalCount = booksAsync.valueOrNull?.length ?? 0;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Flexible(
              child: Text(
                'Koleksi',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (totalCount > 0) ...<Widget>[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$totalCount',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: viewMode == LibraryViewMode.list
                ? 'Tampilan Grid'
                : 'Tampilan Daftar',
            onPressed: () {
              ref.read(libraryViewModeProvider.notifier).state =
                  viewMode == LibraryViewMode.list
                  ? LibraryViewMode.grid
                  : LibraryViewMode.list;
            },
            icon: Icon(
              viewMode == LibraryViewMode.list
                  ? Icons.grid_view_rounded
                  : Icons.view_list_rounded,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton.filledTonal(
              tooltip: 'Impor PDF',
              onPressed: isImporting
                  ? null
                  : () => LibraryImportActions.importPdf(context, ref),
              icon: const Icon(Icons.upload_file_rounded, size: 20),
            ),
          ),
        ],
      ),
      floatingActionButton: totalCount > 0 && !isImporting
          ? FloatingActionButton.extended(
              onPressed: () => LibraryImportActions.importPdf(context, ref),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Impor PDF'),
            )
          : null,
      body: Column(
        children: <Widget>[
          if (totalCount > 0 || searchQuery.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: const _LibrarySearchBar(),
            ),
          if (importProgress != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: ImportProgressBanner(progress: importProgress),
            ),
          Expanded(
            child: booksAsync.when(
              loading: () =>
                  const NarraLoadingView(message: 'Memuat koleksi buku...'),
              error: (Object error, StackTrace stackTrace) =>
                  NarraErrorView.fromUserFacingError(
                    ErrorMapper.toUserFacingError(error),
                    retryLabel: 'Muat Ulang',
                    onRetry: () =>
                        ref.read(libraryControllerProvider.notifier).refresh(),
                  ),
              data: (List<BookWithProgress> allBooks) {
                if (allBooks.isEmpty) {
                  return NarraEmptyView(
                    icon: Icons.library_books_outlined,
                    title: 'Koleksi masih kosong',
                    message:
                        'Impor file PDF dari perangkat Anda untuk mulai membaca dan mendengarkan dengan NARRA.',
                    actionLabel: isImporting
                        ? 'Sedang Mengimpor...'
                        : 'Impor PDF Pertama',
                    onAction: isImporting
                        ? null
                        : () => LibraryImportActions.importPdf(context, ref),
                  );
                }

                final List<BookWithProgress> filtered =
                    LibraryController.filterBooks(allBooks, searchQuery);

                if (filtered.isEmpty) {
                  return NarraEmptyView(
                    icon: Icons.search_off_rounded,
                    title: 'Buku tidak ditemukan',
                    message:
                        'Tidak ada buku yang cocok dengan "$searchQuery". Coba kata kunci judul atau penulis lain.',
                    actionLabel: 'Hapus Pencarian',
                    onAction: () {
                      ref.read(librarySearchQueryProvider.notifier).state = '';
                    },
                  );
                }

                return RefreshIndicator(
                  onRefresh: () =>
                      ref.read(libraryControllerProvider.notifier).refresh(),
                  child: viewMode == LibraryViewMode.list
                      ? _BookListView(books: filtered)
                      : _BookGridView(books: filtered),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _LibrarySearchBar extends ConsumerStatefulWidget {
  const _LibrarySearchBar();

  @override
  ConsumerState<_LibrarySearchBar> createState() => _LibrarySearchBarState();
}

class _LibrarySearchBarState extends ConsumerState<_LibrarySearchBar> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: ref.read(librarySearchQueryProvider),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String query = ref.watch(librarySearchQueryProvider);
    if (_controller.text != query) {
      _controller.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    }

    return TextField(
      controller: _controller,
      textInputAction: TextInputAction.search,
      onChanged: (String value) {
        ref.read(librarySearchQueryProvider.notifier).state = value;
      },
      decoration: InputDecoration(
        hintText: 'Cari judul atau penulis...',
        prefixIcon: const Icon(Icons.search_rounded, size: 20),
        suffixIcon: query.isNotEmpty
            ? IconButton(
                tooltip: 'Hapus pencarian',
                onPressed: () {
                  _controller.clear();
                  ref.read(librarySearchQueryProvider.notifier).state = '';
                },
                icon: const Icon(Icons.close_rounded, size: 18),
              )
            : null,
      ),
    );
  }
}

class _BookListView extends ConsumerWidget {
  const _BookListView({required this.books});

  final List<BookWithProgress> books;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 104),
      itemCount: books.length,
      separatorBuilder: (BuildContext context, int index) =>
          const SizedBox(height: 12),
      itemBuilder: (BuildContext context, int index) {
        final BookWithProgress item = books[index];
        return BookListTile(
          item: item,
          onTap: () => context.push('/reader/${item.book.id}'),
          onListen: () => context.push('/reader/${item.book.id}?autoplay=1'),
          onExtractOcr: () =>
              LibraryImportActions.runOcrForBook(context, ref, item.book),
          onRemove: () =>
              LibraryImportActions.confirmAndDeleteBook(context, ref, item),
        );
      },
    );
  }
}

class _BookGridView extends ConsumerWidget {
  const _BookGridView({required this.books});

  final List<BookWithProgress> books;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final int crossAxisCount = constraints.maxWidth >= 720
            ? 4
            : constraints.maxWidth >= 520
            ? 3
            : 2;

        return GridView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 104),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 0.62,
          ),
          itemCount: books.length,
          itemBuilder: (BuildContext context, int index) {
            final BookWithProgress item = books[index];
            return BookGridCard(
              item: item,
              onTap: () => context.push('/reader/${item.book.id}'),
              onListen: () =>
                  context.push('/reader/${item.book.id}?autoplay=1'),
              onExtractOcr: () =>
                  LibraryImportActions.runOcrForBook(context, ref, item.book),
              onRemove: () =>
                  LibraryImportActions.confirmAndDeleteBook(context, ref, item),
            );
          },
        );
      },
    );
  }
}
