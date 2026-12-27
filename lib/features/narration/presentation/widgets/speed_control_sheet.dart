import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/features/narration/domain/playback_state.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:narra/features/narration/presentation/widgets/mood_indicator_badge.dart';
import 'package:narra/features/narration/presentation/widgets/voice_engine_badge.dart';

/// Bottom sheet providing unified control over global base narration speed,
/// Adaptive Pacing toggle, and temporary manual tempo override.
class SpeedControlSheet extends ConsumerWidget {
  const SpeedControlSheet({super.key});

  static const List<double> _speedPresets = <double>[
    0.75,
    1.0,
    1.25,
    1.5,
    1.75,
  ];

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext context) => const SpeedControlSheet(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final PlaybackState state = ref.watch(narrationControllerProvider);
    final NarrationController controller = ref.read(
      narrationControllerProvider.notifier,
    );

    final double effectiveMultiplier = state.userRateOverride ??
        (state.adaptivePacingEnabled
            ? (state.currentMetadata?.rateMultiplier ?? 1.0)
            : 1.0);

    final String pacingSummary;
    if (state.userRateOverride != null) {
      pacingSummary =
          'Dasar ${state.baseRate.toStringAsFixed(2)}x × Override ${state.userRateOverride!.toStringAsFixed(2)}x';
    } else if (state.adaptivePacingEnabled) {
      pacingSummary =
          'Dasar ${state.baseRate.toStringAsFixed(2)}x × Adaptif ${effectiveMultiplier.toStringAsFixed(2)}x';
    } else {
      pacingSummary = 'Tempo tetap (Adaptive Pacing nonaktif)';
    }

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            4,
            20,
            24 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Kecepatan & Adaptive Pacing',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      pacingSummary,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${state.effectiveRate.toStringAsFixed(2)}x',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Base narration speed slider
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Expanded(
                child: Text(
                  'Kecepatan Dasar',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${state.baseRate.toStringAsFixed(2)}x',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
          Slider(
            value: AppLimits.clampBaseRate(state.baseRate),
            min: AppLimits.minBaseRate,
            max: AppLimits.maxBaseRate,
            divisions: 30,
            label: '${state.baseRate.toStringAsFixed(2)}x',
            onChanged: (double value) {
              final double snapped = (value * 20).round() / 20.0;
              controller.setBaseRate(snapped);
            },
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _speedPresets.map((double preset) {
              final bool selected = (state.baseRate - preset).abs() < 0.02;
              return ChoiceChip(
                label: Text('${preset.toStringAsFixed(preset == 1.0 ? 1 : 2)}x'),
                selected: selected,
                onSelected: (_) => controller.setBaseRate(preset),
              );
            }).toList(growable: false),
          ),

          const SizedBox(height: 18),
          const Divider(),
          const SizedBox(height: 8),

          // Adaptive pacing toggle
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Adaptive Pacing', style: theme.textTheme.titleSmall),
            subtitle: Text(
              'Menyesuaikan tempo & jeda antarparagraf secara lokal berdasarkan konteks teks.',
              style: theme.textTheme.bodySmall,
            ),
            value: state.adaptivePacingEnabled,
            onChanged: (bool enabled) => controller.setAdaptivePacing(enabled),
          ),

          if (state.hasActiveBook && state.adaptivePacingEnabled) ...<Widget>[
            const SizedBox(height: 8),
            MoodIndicatorBadge(metadata: state.currentMetadata),
            if (state.aiFallbackNotice != null) ...<Widget>[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.amber.shade700.withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: Colors.amber.shade800,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        state.aiFallbackNotice!,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(width: 4),
                    TextButton(
                      onPressed: () => controller.refreshAiPacing(),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('Coba Lagi'),
                    ),
                  ],
                ),
              ),
            ],
          ],

          const SizedBox(height: 10),
          VoiceEngineBadge(
            engine: state.activeVoiceEngine,
            isSynthesizing: state.isSynthesizingAudio,
            fallbackNotice: state.voiceFallbackNotice,
          ),

          const SizedBox(height: 16),
          const Divider(),
          const SizedBox(height: 12),

          // Manual temporary override for current listening session
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Override Tempo Manual (Sementara)',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      state.userRateOverride != null
                          ? 'Aktif: ${state.userRateOverride!.toStringAsFixed(2)}x untuk sesi ini'
                          : 'Mengikuti profil tempo otomatis',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (state.userRateOverride != null) ...<Widget>[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => controller.setTemporaryRateOverride(null),
                  child: const Text('Reset'),
                ),
              ],
            ],
          ),
          Slider(
            value: AppLimits.clampRateMultiplier(
              state.userRateOverride ?? 1.0,
            ),
            min: AppLimits.minRateMultiplier,
            max: AppLimits.maxRateMultiplier,
            divisions: 10,
            label:
                '${(state.userRateOverride ?? 1.0).toStringAsFixed(2)}x',
            onChanged: (double value) {
              final double snapped = (value * 20).round() / 20.0;
              controller.setTemporaryRateOverride(snapped);
            },
          ),
        ],
      ),
    ),
      ),
    );
  }
}
