import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:narra/app/theme/app_typography.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/domain/playback_state.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:narra/features/narration/presentation/widgets/mood_indicator_badge.dart';
import 'package:narra/features/narration/presentation/widgets/speed_control_sheet.dart';
import 'package:narra/features/narration/presentation/widgets/voice_engine_badge.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/shared/widgets/book_cover_widget.dart';
import 'package:narra/shared/widgets/state_views.dart';

/// Full-screen immersive Now Playing view (PRD Section 11.2).
class NowPlayingScreen extends ConsumerWidget {
  const NowPlayingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final PlaybackState state = ref.watch(narrationControllerProvider);
    final NarrationController controller = ref.read(
      narrationControllerProvider.notifier,
    );

    if (!state.hasActiveBook) {
      return Scaffold(
        appBar: AppBar(title: const Text('Now Playing')),
        body: NarraEmptyView(
          icon: Icons.headphones_rounded,
          title: 'Belum ada narasi aktif',
          message:
              'Buka salah satu buku dari Library lalu tekan Play untuk mulai mendengarkan dengan Adaptive Pacing.',
          actionLabel: 'Buka Library',
          onAction: () => context.go('/library'),
        ),
      );
    }

    final Book book = state.book!;
    final TextSegment? segment = state.currentSegment;
    final int totalSegments = state.segments.length;
    final int displayIndex = (state.currentIndex + 1).clamp(1, totalSegments);
    final int percentInt = (state.progressPercent * 100).round();
    final bool hasPrevious = state.currentIndex > 0;
    final bool hasNext = state.currentIndex + 1 < totalSegments;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text('Now Playing'),
            Text(
              segment?.pageNumber != null
                  ? 'Halaman ${segment!.pageNumber} · Paragraf $displayIndex / $totalSegments'
                  : 'Paragraf $displayIndex / $totalSegments',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: 'Buka Reader',
            onPressed: () => context.push('/reader/${book.id}'),
            icon: const Icon(Icons.menu_book_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              // Cover with subtle elevation
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: theme.colorScheme.shadow.withValues(alpha: 0.28),
                      blurRadius: 24,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: BookCoverWidget(
                  title: book.title,
                  author: book.author,
                  coverPath: book.coverPath,
                  width: 172,
                  height: 236,
                  borderRadius: 18,
                ),
              ),
              const SizedBox(height: 22),

              // Book title & author
              Text(
                book.title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineMedium,
              ),
              if (book.author != null &&
                  book.author!.trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 4),
                Text(
                  book.author!,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ],
              const SizedBox(height: 18),

              // Mood & intensity pacing indicator
              if (state.adaptivePacingEnabled)
                MoodIndicatorBadge(metadata: state.currentMetadata)
              else
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: theme.colorScheme.outline),
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.speed_rounded,
                        size: 18,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Adaptive Pacing nonaktif · Tempo tetap ${state.effectiveRate.toStringAsFixed(2)}x',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),

              const SizedBox(height: 10),
              VoiceEngineBadge(
                engine: state.activeVoiceEngine,
                isSynthesizing: state.isSynthesizingAudio,
                fallbackNotice: state.voiceFallbackNotice,
              ),

              // Error notice if TTS failed
              if (state.status == PlaybackStatus.error &&
                  state.errorMessage != null) ...<Widget>[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.error.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: theme.colorScheme.error.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Icon(
                            Icons.error_outline_rounded,
                            size: 18,
                            color: theme.colorScheme.error,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Kendala Narasi TTS',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        state.errorMessage!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton.tonal(
                          onPressed: () => controller.play(),
                          child: const Text('Coba Lagi'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              // Current segment excerpt with synchronized word highlight
              if (segment != null) ...<Widget>[
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(maxHeight: 168),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: theme.colorScheme.outline),
                  ),
                  child: SingleChildScrollView(
                    child: _HighlightedExcerptText(
                      content: segment.content,
                      wordStart: state.activeWordStart,
                      wordEnd: state.activeWordEnd,
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 18),

              // Progress scrubber
              if (totalSegments > 1)
                Slider(
                  value: state.currentIndex
                      .clamp(0, totalSegments - 1)
                      .toDouble(),
                  min: 0,
                  max: (totalSegments - 1).toDouble(),
                  onChanged: (double value) {
                    controller.jumpToSegment(
                      value.round(),
                      autoPlay: state.isPlaying,
                    );
                  },
                )
              else
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: state.progressPercent,
                    minHeight: 6,
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'Paragraf $displayIndex dari $totalSegments',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '$percentInt%',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              // Primary transport controls (sized to fit >=48dp targets cleanly at 360px+)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: <Widget>[
                    IconButton.outlined(
                      tooltip: 'Hentikan',
                      onPressed: () => controller.stop(),
                      icon: const Icon(Icons.stop_rounded),
                    ),
                    IconButton.filledTonal(
                      tooltip: 'Paragraf sebelumnya',
                      iconSize: 28,
                      onPressed: hasPrevious
                          ? () => controller.previousSegment()
                          : null,
                      icon: const Icon(Icons.skip_previous_rounded),
                    ),
                    SizedBox(
                      width: 64,
                      height: 64,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          shape: const CircleBorder(),
                          padding: EdgeInsets.zero,
                        ),
                        onPressed: state.status == PlaybackStatus.loading
                            ? null
                            : () => controller.togglePlayPause(),
                        child: state.status == PlaybackStatus.loading
                            ? SizedBox(
                                width: 26,
                                height: 26,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.8,
                                  color: theme.colorScheme.onPrimary,
                                ),
                              )
                            : Icon(
                                state.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 32,
                              ),
                      ),
                    ),
                    IconButton.filledTonal(
                      tooltip: 'Paragraf berikutnya',
                      iconSize: 28,
                      onPressed: hasNext
                          ? () => controller.nextSegment()
                          : null,
                      icon: const Icon(Icons.skip_next_rounded),
                    ),
                    IconButton.outlined(
                      tooltip: 'Buka di Reader',
                      onPressed: () => context.push('/reader/${book.id}'),
                      icon: const Icon(Icons.chrome_reader_mode_outlined),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 22),

              // Speed, Adaptive Pacing, and Reader action strip
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: <Widget>[
                  ActionChip(
                    avatar: const Icon(Icons.speed_rounded, size: 18),
                    label: Text(
                      'Kecepatan ${state.effectiveRate.toStringAsFixed(2)}x',
                    ),
                    onPressed: () => SpeedControlSheet.show(context),
                  ),
                  FilterChip(
                    avatar: Icon(
                      state.adaptivePacingEnabled
                          ? Icons.auto_awesome_rounded
                          : Icons.linear_scale_rounded,
                      size: 17,
                    ),
                    label: Text(
                      state.adaptivePacingEnabled
                          ? 'Adaptive: Aktif'
                          : 'Adaptive: Mati',
                    ),
                    selected: state.adaptivePacingEnabled,
                    onSelected: (bool value) =>
                        controller.setAdaptivePacing(value),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.menu_book_rounded, size: 18),
                    label: const Text('Buka Reader'),
                    onPressed: () => context.push('/reader/${book.id}'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HighlightedExcerptText extends StatelessWidget {
  const _HighlightedExcerptText({
    required this.content,
    required this.wordStart,
    required this.wordEnd,
  });

  final String content;
  final int? wordStart;
  final int? wordEnd;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TextStyle baseStyle = AppTypography.readingBody(
      fontSize: 16,
      color: theme.colorScheme.onSurface,
      height: 1.6,
    );

    final int? start = wordStart;
    final int? end = wordEnd;
    if (start == null ||
        end == null ||
        start < 0 ||
        end <= start ||
        end > content.length) {
      return Text(content, style: baseStyle);
    }

    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: <InlineSpan>[
          if (start > 0) TextSpan(text: content.substring(0, start)),
          TextSpan(
            text: content.substring(start, end),
            style: baseStyle.copyWith(
              backgroundColor: theme.colorScheme.primary.withValues(
                alpha: 0.28,
              ),
              color: theme.colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (end < content.length) TextSpan(text: content.substring(end)),
        ],
      ),
    );
  }
}
