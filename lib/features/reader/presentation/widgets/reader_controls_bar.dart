import 'package:flutter/material.dart';
import 'package:narra/app/theme/app_theme.dart';
import 'package:narra/app/theme/app_typography.dart';
import 'package:narra/features/narration/domain/playback_state.dart';
import 'package:narra/features/narration/presentation/widgets/mood_indicator_badge.dart';
import 'package:narra/features/narration/presentation/widgets/voice_engine_badge.dart';

/// Compact, one-hand accessible bottom control bar for [ReaderScreen].
class ReaderControlsBar extends StatelessWidget {
  const ReaderControlsBar({
    super.key,
    required this.readerColors,
    required this.currentSegmentIndex,
    required this.totalSegments,
    required this.currentPage,
    required this.totalPages,
    required this.progressPercent,
    required this.playbackState,
    required this.isActiveBookInNarration,
    required this.onSeekSegment,
    required this.onPrevious,
    required this.onTogglePlayPause,
    required this.onNext,
    required this.onStop,
    required this.onOpenSpeedSheet,
    required this.onOpenNowPlaying,
    this.onRunOcr,
  });

  final ReaderColors readerColors;
  final int currentSegmentIndex;
  final int totalSegments;
  final int currentPage;
  final int totalPages;
  final double progressPercent;
  final PlaybackState playbackState;
  final bool isActiveBookInNarration;
  final ValueChanged<int> onSeekSegment;
  final VoidCallback onPrevious;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onNext;
  final VoidCallback onStop;
  final VoidCallback onOpenSpeedSheet;
  final VoidCallback onOpenNowPlaying;
  final VoidCallback? onRunOcr;

  @override
  Widget build(BuildContext context) {
    if (totalSegments <= 0) {
      return _buildScanOnlyFooter(context);
    }

    final bool isPlaying = isActiveBookInNarration && playbackState.isPlaying;
    final bool isPaused = isActiveBookInNarration && playbackState.isPaused;
    final bool isLoading =
        isActiveBookInNarration &&
        playbackState.status == PlaybackStatus.loading;
    final bool isError =
        isActiveBookInNarration && playbackState.status == PlaybackStatus.error;
    final bool showStopButton = isPlaying || isPaused || isLoading || isError;
    final bool canNavigateSegments = totalSegments > 0;
    final bool canGoPrevious = canNavigateSegments && currentSegmentIndex > 0;
    final bool canGoNext =
        canNavigateSegments && currentSegmentIndex < totalSegments - 1;

    final double displayedRate = isActiveBookInNarration
        ? playbackState.effectiveRate
        : playbackState.baseRate;
    final bool showMoodBadge =
        isActiveBookInNarration &&
        playbackState.adaptivePacingEnabled &&
        playbackState.currentMetadata != null;
    final bool showVoiceBadge =
        isActiveBookInNarration &&
        (playbackState.isSynthesizingAudio ||
            playbackState.activeVoiceEngine != VoiceEngineSource.android);

    final int percentInt = (progressPercent.clamp(0.0, 1.0) * 100).round();
    final Color onAccentColor = readerColors.brightness == Brightness.dark
        ? const Color(0xFF0E0D16)
        : Colors.white;

    return Container(
      decoration: BoxDecoration(
        color: readerColors.surfaceBackground,
        border: Border(top: BorderSide(color: readerColors.divider, width: 1)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // Slim scrubbable progress bar
              if (totalSegments > 1)
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: readerColors.accent,
                    inactiveTrackColor: readerColors.divider,
                    thumbColor: readerColors.accent,
                    overlayColor: readerColors.accent.withValues(alpha: 0.16),
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 14,
                    ),
                  ),
                  child: Slider(
                    value: currentSegmentIndex
                        .clamp(0, totalSegments - 1)
                        .toDouble(),
                    min: 0,
                    max: (totalSegments - 1).toDouble(),
                    onChanged: (double value) {
                      onSeekSegment(value.round());
                    },
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: progressPercent.clamp(0.0, 1.0),
                      minHeight: 3,
                      backgroundColor: readerColors.divider,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        readerColors.accent,
                      ),
                    ),
                  ),
                ),

              // Position readout + Adaptive Pacing mood badge
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        _formatPositionReadout(percentInt),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppTypography.uiFontFamily,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: readerColors.secondaryText,
                        ),
                      ),
                    ),
                    if (showMoodBadge) ...<Widget>[
                      const SizedBox(width: 8),
                      MoodIndicatorBadge(
                        metadata: playbackState.currentMetadata!,
                        compact: true,
                      ),
                    ],
                  ],
                ),
              ),
              // Subtle Gemini / Fallback / Synthesizing voice engine badge
              if (showVoiceBadge) ...<Widget>[
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: VoiceEngineBadge(
                      engine: playbackState.activeVoiceEngine,
                      isSynthesizing: playbackState.isSynthesizingAudio,
                      compact: true,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),

              // Compact one-hand playback row (fits cleanly down to 360px)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  // Speed & Adaptive Pacing quick button
                  _SpeedPillButton(
                    rate: displayedRate,
                    adaptiveEnabled: playbackState.adaptivePacingEnabled,
                    readerColors: readerColors,
                    onPressed: onOpenSpeedSheet,
                  ),

                  // Previous segment
                  IconButton(
                    tooltip: 'Paragraf sebelumnya',
                    onPressed: canGoPrevious ? onPrevious : null,
                    padding: EdgeInsets.zero,
                    iconSize: 26,
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 48,
                    ),
                    color: readerColors.primaryText,
                    disabledColor: readerColors.secondaryText.withValues(
                      alpha: 0.35,
                    ),
                    icon: const Icon(Icons.skip_previous_rounded),
                  ),

                  // Primary Play/Pause button
                  Semantics(
                    button: true,
                    label: isPlaying ? 'Jeda narasi' : 'Putar narasi',
                    child: Material(
                      color: canNavigateSegments
                          ? readerColors.accent
                          : readerColors.divider,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: canNavigateSegments ? onTogglePlayPause : null,
                        child: SizedBox(
                          width: 48,
                          height: 48,
                          child: Center(
                            child: isLoading
                                ? SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: onAccentColor,
                                    ),
                                  )
                                : Icon(
                                    isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    size: 28,
                                    color: canNavigateSegments
                                        ? onAccentColor
                                        : readerColors.secondaryText,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Next segment
                  IconButton(
                    tooltip: 'Paragraf berikutnya',
                    onPressed: canGoNext ? onNext : null,
                    padding: EdgeInsets.zero,
                    iconSize: 26,
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 48,
                    ),
                    color: readerColors.primaryText,
                    disabledColor: readerColors.secondaryText.withValues(
                      alpha: 0.35,
                    ),
                    icon: const Icon(Icons.skip_next_rounded),
                  ),

                  // Direct Stop control when narration is active/paused/error
                  if (showStopButton)
                    IconButton(
                      tooltip: 'Hentikan narasi',
                      onPressed: onStop,
                      padding: EdgeInsets.zero,
                      iconSize: 22,
                      constraints: const BoxConstraints(
                        minWidth: 44,
                        minHeight: 48,
                      ),
                      color: readerColors.primaryText,
                      icon: const Icon(Icons.stop_rounded),
                    ),

                  // Expand to Now Playing
                  IconButton(
                    tooltip: 'Buka Now Playing',
                    onPressed: canNavigateSegments ? onOpenNowPlaying : null,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 48,
                    ),
                    color: readerColors.primaryText,
                    disabledColor: readerColors.secondaryText.withValues(
                      alpha: 0.35,
                    ),
                    icon: const Icon(Icons.open_in_full_rounded, size: 21),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildScanOnlyFooter(BuildContext context) {
    final int safeTotalPages = totalPages < 1 ? 1 : totalPages;
    final int safeCurrentPage = currentPage.clamp(1, safeTotalPages);
    final int percentInt = (progressPercent.clamp(0.0, 1.0) * 100).round();

    return Container(
      decoration: BoxDecoration(
        color: readerColors.surfaceBackground,
        border: Border(top: BorderSide(color: readerColors.divider, width: 1)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: progressPercent.clamp(0.0, 1.0),
                  minHeight: 3,
                  backgroundColor: readerColors.divider,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    readerColors.accent,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Icon(
                    Icons.picture_as_pdf_outlined,
                    size: 16,
                    color: readerColors.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Mode Halaman PDF · Hal. $safeCurrentPage / $safeTotalPages',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppTypography.uiFontFamily,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: readerColors.primaryText,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '$percentInt%',
                    style: TextStyle(
                      fontFamily: AppTypography.uiFontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: readerColors.accent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  Icon(
                    Icons.volume_off_outlined,
                    size: 14,
                    color: readerColors.secondaryText,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Narasi suara tidak tersedia (PDF scan)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppTypography.uiFontFamily,
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                        color: readerColors.secondaryText,
                      ),
                    ),
                  ),
                  if (onRunOcr != null) ...<Widget>[
                    const SizedBox(width: 8),
                    Tooltip(
                      message: 'Ekstrak teks dengan OCR offline',
                      child: Material(
                        color: readerColors.accent.withValues(alpha: 0.14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(
                            color: readerColors.accent.withValues(alpha: 0.45),
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: onRunOcr,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.document_scanner_outlined,
                                  size: 14,
                                  color: readerColors.accent,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'OCR',
                                  style: TextStyle(
                                    fontFamily: AppTypography.uiFontFamily,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: readerColors.accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatPositionReadout(int percentInt) {
    final int safeTotalPages = totalPages < 1 ? 1 : totalPages;
    final String pagePart = 'Hal. $currentPage/$safeTotalPages';
    if (totalSegments <= 0) {
      return '$pagePart · $percentInt%';
    }
    return '$pagePart · Segmen ${currentSegmentIndex + 1}/$totalSegments · $percentInt%';
  }
}

class _SpeedPillButton extends StatelessWidget {
  const _SpeedPillButton({
    required this.rate,
    required this.adaptiveEnabled,
    required this.readerColors,
    required this.onPressed,
  });

  final double rate;
  final bool adaptiveEnabled;
  final ReaderColors readerColors;
  final VoidCallback onPressed;

  String _formatRate(double value) {
    final String fixed = value.toStringAsFixed(2);
    if (fixed.endsWith('0')) {
      return '${value.toStringAsFixed(1)}x';
    }
    return '${fixed}x';
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Kecepatan & Adaptive Pacing',
      child: Material(
        color: readerColors.canvasBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: adaptiveEnabled
                ? readerColors.accent.withValues(alpha: 0.5)
                : readerColors.divider,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 50, minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (adaptiveEnabled) ...<Widget>[
                    Icon(
                      Icons.auto_awesome_rounded,
                      size: 13,
                      color: readerColors.accent,
                    ),
                    const SizedBox(width: 3),
                  ],
                  Text(
                    _formatRate(rate),
                    style: TextStyle(
                      fontFamily: AppTypography.uiFontFamily,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: readerColors.primaryText,
                    ),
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
