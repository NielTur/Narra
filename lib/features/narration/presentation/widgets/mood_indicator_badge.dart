import 'package:flutter/material.dart';
import 'package:narra/app/theme/app_colors.dart';
import 'package:narra/features/narration/domain/narration_metadata.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';

/// Displays the current segment's detected narrative pacing mood, tempo
/// multiplier, and intensity transparently (PRD Sections 5.5, 6.6 & 11.3).
///
/// Uses both icon and text label alongside color so status is never conveyed
/// by color alone.
class MoodIndicatorBadge extends StatelessWidget {
  const MoodIndicatorBadge({
    super.key,
    required this.metadata,
    this.compact = false,
  });

  final NarrationMetadata? metadata;
  final bool compact;

  static IconData iconForMood(NarrationMood mood) {
    return switch (mood) {
      NarrationMood.calm => Icons.spa_outlined,
      NarrationMood.dialogue => Icons.chat_bubble_outline_rounded,
      NarrationMood.romantic => Icons.favorite_border_rounded,
      NarrationMood.tense => Icons.bolt_rounded,
      NarrationMood.action => Icons.flash_on_rounded,
      NarrationMood.emotional => Icons.water_drop_outlined,
      NarrationMood.unknown => Icons.graphic_eq_rounded,
    };
  }

  /// Returns a high-contrast foreground shade for light/sepia surfaces while
  /// keeping luminous mood accents on dark surfaces.
  static Color _foregroundAccent(Color base, Brightness brightness) {
    if (brightness == Brightness.dark) return base;
    final HSLColor hsl = HSLColor.fromColor(base);
    return hsl
        .withLightness((hsl.lightness * 0.48).clamp(0.22, 0.34))
        .withSaturation((hsl.saturation * 1.12).clamp(0.35, 0.92))
        .toColor();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final NarrationMood mood = metadata?.mood ?? NarrationMood.unknown;
    final Color accent = AppColors.moodColor(mood);
    final Color foregroundAccent = _foregroundAccent(accent, theme.brightness);
    final double rate = metadata?.rateMultiplier ?? 1.0;
    final double intensity = (metadata?.intensity ?? 0.25).clamp(0.0, 1.0);
    final int pauseMs = metadata?.pauseAfterMs ?? 300;
    final NarrationSource source = metadata?.source ?? NarrationSource.fallback;

    if (compact) {
      return Semantics(
        label:
            'Tempo adaptif ${mood.displayLabel}, pengali ${rate.toStringAsFixed(2)} kali',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: accent.withValues(
              alpha: theme.brightness == Brightness.light ? 0.16 : 0.14,
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: foregroundAccent.withValues(alpha: 0.40),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: foregroundAccent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Icon(iconForMood(mood), size: 13, color: foregroundAccent),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  mood.displayLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '${rate.toStringAsFixed(2)}x',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: foregroundAccent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Semantics(
      label:
          'Profil tempo ${mood.displayLabel}, intensitas ${(intensity * 100).round()} persen, '
          'tempo ${rate.toStringAsFixed(2)} kali, jeda $pauseMs milidetik, sumber ${source.displayLabel}',
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: foregroundAccent.withValues(alpha: 0.38),
            width: 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    iconForMood(mood),
                    size: 16,
                    color: foregroundAccent,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: foregroundAccent,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Tempo ${mood.displayLabel}',
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${rate.toStringAsFixed(2)}x relatif · jeda $pauseMs ms',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    source.displayLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Text(
                  'Intensitas',
                  style: theme.textTheme.labelSmall,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: intensity,
                      minHeight: 5,
                      backgroundColor: theme.colorScheme.outlineVariant,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        foregroundAccent,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '${(intensity * 100).round()}%',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
