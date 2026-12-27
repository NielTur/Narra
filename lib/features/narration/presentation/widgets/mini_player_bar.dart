import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:narra/app/theme/app_colors.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/narration/domain/playback_state.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:narra/features/narration/presentation/widgets/voice_engine_badge.dart';
import 'package:narra/shared/widgets/book_cover_widget.dart';

/// Persistent compact playback bar rendered above the bottom NavigationBar
/// whenever a narration session is active (playing, paused, loading, completed,
/// or error). Collapses cleanly via [SizedBox.shrink] when idle or stopped.
class MiniPlayerBar extends ConsumerWidget {
  const MiniPlayerBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final PlaybackState state = ref.watch(narrationControllerProvider);
    if (!state.hasActiveBook ||
        state.status == PlaybackStatus.idle ||
        state.status == PlaybackStatus.stopped) {
      return const SizedBox.shrink();
    }

    final Book book = state.book!;
    final ThemeData theme = Theme.of(context);
    final NarrationController controller = ref.read(
      narrationControllerProvider.notifier,
    );
    final NarrationMood mood =
        state.currentMetadata?.mood ?? NarrationMood.unknown;
    final Color moodColor = state.status == PlaybackStatus.error
        ? theme.colorScheme.error
        : AppColors.moodColor(mood);

    final String engineLabel = VoiceEngineBadge.labelFor(
      state.activeVoiceEngine,
    );
    final String statusText = switch (state.status) {
      PlaybackStatus.error => 'Gangguan TTS · Ketuk untuk lihat',
      PlaybackStatus.completed => 'Selesai dibacakan',
      PlaybackStatus.loading =>
        state.isSynthesizingAudio
            ? 'Menyiapkan suara natural...'
            : 'Menyiapkan narasi...',
      PlaybackStatus.paused =>
        'Dijeda · $engineLabel · ${state.effectiveRate.toStringAsFixed(2)}x',
      PlaybackStatus.playing =>
        '$engineLabel · ${state.adaptivePacingEnabled ? mood.displayLabel : 'Normal'} · ${state.effectiveRate.toStringAsFixed(2)}x',
      PlaybackStatus.idle || PlaybackStatus.stopped => '',
    };

    final bool hasNext = state.currentIndex + 1 < state.segments.length;

    return Material(
      color: theme.colorScheme.surface,
      elevation: 4,
      shadowColor: theme.colorScheme.shadow.withValues(alpha: 0.25),
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: theme.colorScheme.outline, width: 1),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            LinearProgressIndicator(
              value: state.progressPercent,
              minHeight: 2.5,
              backgroundColor: theme.colorScheme.outlineVariant,
              valueColor: AlwaysStoppedAnimation<Color>(
                theme.colorScheme.primary,
              ),
            ),
            InkWell(
              onTap: () => context.push('/now-playing'),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                child: Row(
                  children: <Widget>[
                    BookCoverWidget(
                      title: book.title,
                      author: book.author,
                      coverPath: book.coverPath,
                      width: 36,
                      height: 46,
                      borderRadius: 6,
                      showTypography: false,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            book.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: <Widget>[
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: moodColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  statusText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: state.status == PlaybackStatus.error
                                        ? theme.colorScheme.error
                                        : theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (state.status == PlaybackStatus.loading)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        ),
                      )
                    else
                      IconButton(
                        tooltip: state.isPlaying ? 'Jeda' : 'Putar',
                        onPressed: () => controller.togglePlayPause(),
                        icon: Icon(
                          state.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        ),
                      ),
                    IconButton(
                      tooltip: 'Paragraf berikutnya',
                      onPressed: hasNext
                          ? () => controller.nextSegment()
                          : null,
                      icon: const Icon(Icons.skip_next_rounded),
                    ),
                    IconButton(
                      tooltip: 'Hentikan narasi',
                      onPressed: () => controller.stop(),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
