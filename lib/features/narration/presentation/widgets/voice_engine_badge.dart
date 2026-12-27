import 'package:flutter/material.dart';
import 'package:narra/features/narration/domain/playback_state.dart';

/// Displays the active voice synthesis engine (`Gemini Natural`,
/// `Android Offline`, or `Fallback Offline`), optional synthesizing progress
/// indicator, and non-sensitive fallback notice. Overflow-safe at 360px+.
class VoiceEngineBadge extends StatelessWidget {
  const VoiceEngineBadge({
    super.key,
    required this.engine,
    this.isSynthesizing = false,
    this.fallbackNotice,
    this.compact = false,
  });

  final VoiceEngineSource engine;
  final bool isSynthesizing;
  final String? fallbackNotice;
  final bool compact;

  static String labelFor(VoiceEngineSource engine) {
    return switch (engine) {
      VoiceEngineSource.gemini => 'Gemini Natural',
      VoiceEngineSource.geminiOffline => 'Gemini Offline',
      VoiceEngineSource.android => 'Android Offline',
      VoiceEngineSource.androidFallback => 'Fallback Offline',
    };
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ({IconData icon, Color accent, String label}) meta = switch (engine) {
      VoiceEngineSource.gemini => (
        icon: Icons.auto_awesome_rounded,
        accent: theme.colorScheme.primary,
        label: 'Gemini Natural',
      ),
      VoiceEngineSource.geminiOffline => (
        icon: Icons.offline_pin_outlined,
        accent: theme.colorScheme.secondary,
        label: 'Gemini Offline',
      ),
      VoiceEngineSource.android => (
        icon: Icons.record_voice_over_outlined,
        accent: theme.colorScheme.onSurfaceVariant,
        label: 'Android Offline',
      ),
      VoiceEngineSource.androidFallback => (
        icon: Icons.cloud_off_rounded,
        accent: theme.colorScheme.tertiary,
        label: 'Fallback Offline',
      ),
    };

    if (compact) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: meta.accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: meta.accent.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (isSynthesizing)
              SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: meta.accent,
                ),
              )
            else
              Icon(meta.icon, size: 14, color: meta.accent),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                isSynthesizing ? 'Menyiapkan suara natural...' : meta.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: meta.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: meta.accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: meta.accent.withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              if (isSynthesizing)
                SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: meta.accent,
                  ),
                )
              else
                Icon(meta.icon, size: 16, color: meta.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isSynthesizing
                      ? 'Menyiapkan suara natural...'
                      : 'Mesin Suara: ${meta.label}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: meta.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (!isSynthesizing &&
              engine == VoiceEngineSource.androidFallback &&
              fallbackNotice != null &&
              fallbackNotice!.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              fallbackNotice!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
