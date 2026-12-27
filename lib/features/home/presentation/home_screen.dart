import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:narra/app/theme/app_typography.dart';
import 'package:narra/core/errors/error_mapper.dart';
import 'package:narra/features/home/presentation/widgets/continue_reading_card.dart';
import 'package:narra/features/home/presentation/widgets/library_summary_card.dart';
import 'package:narra/features/home/presentation/widgets/recently_added_shelf.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';
import 'package:narra/features/library/presentation/library_controller.dart';
import 'package:narra/features/library/presentation/widgets/import_progress_banner.dart';
import 'package:narra/features/library/presentation/widgets/library_import_actions.dart';
import 'package:narra/shared/widgets/state_views.dart';

/// Minimalist, immersive Home screen featuring Continue Reading, Recently Added
/// shelf, Library summary, and a thoughtful onboarding Empty State.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final AsyncValue<List<BookWithProgress>> booksAsync = ref.watch(
      libraryControllerProvider,
    );
    final PdfImportProgress? importProgress = ref.watch(importProgressProvider);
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

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'NARRA',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontFamily: AppTypography.readingFontFamily,
                            fontFamilyFallback:
                                AppTypography.readingFontFallback,
                            letterSpacing: 1.4,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Every story has its own rhythm.',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.tonalIcon(
                    onPressed: isImporting
                        ? null
                        : () => LibraryImportActions.importPdf(context, ref),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(44, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    icon: const Icon(Icons.upload_file_rounded, size: 18),
                    label: const Text('Impor PDF'),
                  ),
                ],
              ),
            ),
            if (importProgress != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: ImportProgressBanner(progress: importProgress),
              ),
            Expanded(
              child: booksAsync.when(
                loading: () =>
                    const NarraLoadingView(message: 'Menyiapkan ruang baca...'),
                error: (Object error, StackTrace stackTrace) =>
                    NarraErrorView.fromUserFacingError(
                      ErrorMapper.toUserFacingError(error),
                      retryLabel: 'Muat Ulang',
                      onRetry: () => ref
                          .read(libraryControllerProvider.notifier)
                          .refresh(),
                    ),
                data: (List<BookWithProgress> books) {
                  if (books.isEmpty) {
                    return _HomeEmptyState(
                      isImporting: isImporting,
                      onImportFirstPdf: () =>
                          LibraryImportActions.importPdf(context, ref),
                    );
                  }

                  final BookWithProgress? continueBook =
                      LibraryController.pickContinueReading(books);

                  return RefreshIndicator(
                    onRefresh: () =>
                        ref.read(libraryControllerProvider.notifier).refresh(),
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.only(top: 6, bottom: 32),
                      children: <Widget>[
                        if (continueBook != null) ...<Widget>[
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: ContinueReadingCard(
                              item: continueBook,
                              onContinueReading: () => context.push(
                                '/reader/${continueBook.book.id}',
                              ),
                              onListen: () => context.push(
                                '/reader/${continueBook.book.id}?autoplay=1',
                              ),
                              onExtractOcr: continueBook.book.canResumeOcr
                                  ? () => LibraryImportActions.runOcrForBook(
                                      context,
                                      ref,
                                      continueBook.book,
                                    )
                                  : null,
                            ),
                          ),
                          const SizedBox(height: 24),
                        ],
                        RecentlyAddedShelf(
                          books: books,
                          onOpenBook: (BookWithProgress item) =>
                              context.push('/reader/${item.book.id}'),
                          onOpenLibrary: () => context.go('/library'),
                        ),
                        const SizedBox(height: 24),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: LibrarySummaryCard(
                            books: books,
                            isImporting: isImporting,
                            onOpenLibrary: () => context.go('/library'),
                            onImportPdf: () =>
                                LibraryImportActions.importPdf(context, ref),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeEmptyState extends StatelessWidget {
  const _HomeEmptyState({
    required this.isImporting,
    required this.onImportFirstPdf,
  });

  final bool isImporting;
  final VoidCallback onImportFirstPdf;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.auto_stories_rounded,
                      size: 34,
                      color: colors.primary,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Mulai Ruang Baca Anda',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Impor ebook PDF dari perangkat Anda untuk membaca dengan nyaman atau mendengarkan narasi dengan tempo adaptif.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: isImporting ? null : onImportFirstPdf,
                      icon: const Icon(Icons.upload_file_rounded, size: 20),
                      label: Text(
                        isImporting
                            ? 'Sedang Mengimpor...'
                            : 'Impor PDF Pertama',
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Divider(color: colors.outlineVariant),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 16,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Local-first: koleksi, teks, dan progres membaca disimpan secara lokal di perangkat Anda tanpa perlu akun.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
