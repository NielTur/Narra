import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:narra/features/home/presentation/home_screen.dart';
import 'package:narra/features/library/presentation/library_screen.dart';
import 'package:narra/features/library/presentation/ocr_job_controller.dart';
import 'package:narra/features/library/presentation/widgets/ocr_background_banner.dart';
import 'package:narra/features/narration/presentation/now_playing_screen.dart';
import 'package:narra/features/narration/presentation/widgets/mini_player_bar.dart';
import 'package:narra/features/reader/presentation/reader_screen.dart';
import 'package:narra/features/settings/presentation/settings_screen.dart';

/// Application-wide GoRouter configuration for NARRA.
final Provider<GoRouter> appRouterProvider = Provider<GoRouter>((ref) {
  final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>(
    debugLabel: 'root',
  );
  final GoRouter router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/home',
    routes: <RouteBase>[
      StatefulShellRoute.indexedStack(
        builder: (
          BuildContext context,
          GoRouterState state,
          StatefulNavigationShell navigationShell,
        ) {
          return _NarraShellScaffold(navigationShell: navigationShell);
        },
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/home',
                builder: (BuildContext context, GoRouterState state) {
                  return const HomeScreen();
                },
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/library',
                builder: (BuildContext context, GoRouterState state) {
                  return const LibraryScreen();
                },
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/settings',
                builder: (BuildContext context, GoRouterState state) {
                  return const SettingsScreen();
                },
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/reader/:bookId',
        parentNavigatorKey: rootNavigatorKey,
        builder: (BuildContext context, GoRouterState state) {
          final String bookId = state.pathParameters['bookId']!;
          final bool autoPlay = state.uri.queryParameters['autoplay'] == '1';
          return ReaderScreen(bookId: bookId, autoPlay: autoPlay);
        },
      ),
      GoRoute(
        path: '/now-playing',
        parentNavigatorKey: rootNavigatorKey,
        builder: (BuildContext context, GoRouterState state) {
          return const NowPlayingScreen();
        },
      ),
    ],
  );

  ref.onDispose(router.dispose);
  return router;
});

/// Main tab shell combining the active tab body, persistent
/// [OcrBackgroundBanner], persistent [MiniPlayerBar], and Material 3
/// [NavigationBar].
class _NarraShellScaffold extends ConsumerWidget {
  const _NarraShellScaffold({required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  void _onDestinationSelected(BuildContext context, int index) {
    if (index != navigationShell.currentIndex) {
      ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    }
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);

    ref.listen<OcrJobState>(ocrJobControllerProvider, (
      OcrJobState? previous,
      OcrJobState next,
    ) {
      if (previous == null || !previous.isActive || next.isActive) return;
      if (!next.isInBackground || !context.mounted) return;

      final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
        context,
      );
      if (messenger == null) return;

      if (next.status == OcrJobStatus.completed) {
        final String? finishedBookId = next.bookId;
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                'OCR selesai untuk "${next.bookTitle ?? 'PDF'}": ${next.totalSegments} segmen siap dibaca.',
              ),
              action: finishedBookId != null
                  ? SnackBarAction(
                      label: 'Buka',
                      onPressed: () {
                        if (context.mounted) {
                          context.push('/reader/$finishedBookId');
                        }
                      },
                    )
                  : null,
            ),
          );
        ref.read(ocrJobControllerProvider.notifier).acknowledgeTerminalState();
      } else if (next.status == OcrJobStatus.pausedPartial) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                'OCR dijeda (${next.flushedPages}/${next.totalPages} hal tersimpan). Anda dapat melanjutkannya kapan saja.',
              ),
            ),
          );
        ref.read(ocrJobControllerProvider.notifier).acknowledgeTerminalState();
      } else if (next.status == OcrJobStatus.failed &&
          next.errorMessage != null) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(next.errorMessage!)));
        ref.read(ocrJobControllerProvider.notifier).acknowledgeTerminalState();
      }
    });

    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const OcrBackgroundBanner(),
          const MiniPlayerBar(),
          Divider(
            height: 1,
            thickness: 1,
            color: theme.colorScheme.outline.withValues(alpha: 0.65),
          ),
          NavigationBar(
            selectedIndex: navigationShell.currentIndex,
            onDestinationSelected: (int index) =>
                _onDestinationSelected(context, index),
            destinations: const <NavigationDestination>[
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded),
                label: 'Home',
              ),
              NavigationDestination(
                icon: Icon(Icons.library_books_outlined),
                selectedIcon: Icon(Icons.library_books_rounded),
                label: 'Library',
              ),
              NavigationDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings_rounded),
                label: 'Settings',
              ),
            ],
          ),
        ],
      ),
    );
  }
}
