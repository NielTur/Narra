import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/app/theme/app_theme.dart';
import 'package:narra/app/theme/app_typography.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:narra/features/settings/presentation/settings_controller.dart';

/// Modal bottom sheet allowing readers to switch Reader theme (Dark / Light /
/// Sepia), adjust serif font size (14–32), and toggle auto-scroll.
class ReaderAppearanceSheet extends ConsumerWidget {
  const ReaderAppearanceSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext context) => const ReaderAppearanceSheet(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<UserSettings> settingsAsync = ref.watch(
      settingsControllerProvider,
    );
    final UserSettings settings =
        settingsAsync.valueOrNull ?? UserSettings.defaults();
    final ReaderColors previewColors = ReaderColors.forMode(
      settings.readerTheme,
    );

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Tampilan Baca',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Tutup',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Live typography preview
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: previewColors.canvasBackground,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: previewColors.divider),
              ),
              child: Text(
                'Setiap cerita memiliki ritmenya sendiri.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.readingBody(
                  fontSize: settings.fontSize,
                  color: previewColors.primaryText,
                  height: 1.5,
                ),
              ),
            ),
            const SizedBox(height: 20),

            // Reader theme selector (Dark / Light / Sepia)
            Text('Tema Kanvas', style: theme.textTheme.titleSmall),
            const SizedBox(height: 10),
            Row(
              children: ReaderThemeMode.values.map((ReaderThemeMode mode) {
                final bool selected = settings.readerTheme == mode;
                final ReaderColors swatch = ReaderColors.forMode(mode);
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: mode == ReaderThemeMode.values.last ? 0 : 10,
                    ),
                    child: _ThemeSwatchCard(
                      label: mode.displayLabel,
                      swatch: swatch,
                      selected: selected,
                      accentBorderColor: theme.colorScheme.primary,
                      onTap: () {
                        ref
                            .read(settingsControllerProvider.notifier)
                            .updateReaderTheme(mode);
                      },
                    ),
                  ),
                );
              }).toList(growable: false),
            ),
            const SizedBox(height: 22),

            // Font size slider (14 - 32)
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Ukuran Huruf',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${settings.fontSize.round()} pt',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                IconButton(
                  tooltip: 'Perkecil huruf',
                  onPressed: settings.fontSize > AppLimits.minFontSize
                      ? () {
                          ref
                              .read(settingsControllerProvider.notifier)
                              .updateFontSize(settings.fontSize - 1);
                        }
                      : null,
                  icon: const Text(
                    'A-',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
                Expanded(
                  child: Slider(
                    value: AppLimits.clampFontSize(settings.fontSize),
                    min: AppLimits.minFontSize,
                    max: AppLimits.maxFontSize,
                    divisions:
                        (AppLimits.maxFontSize - AppLimits.minFontSize).round(),
                    label: '${settings.fontSize.round()} pt',
                    onChanged: (double value) {
                      ref
                          .read(settingsControllerProvider.notifier)
                          .updateFontSize(value.roundToDouble());
                    },
                  ),
                ),
                IconButton(
                  tooltip: 'Perbesar huruf',
                  onPressed: settings.fontSize < AppLimits.maxFontSize
                      ? () {
                          ref
                              .read(settingsControllerProvider.notifier)
                              .updateFontSize(settings.fontSize + 1);
                        }
                      : null,
                  icon: const Text(
                    'A+',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Divider(),
            const SizedBox(height: 4),

            // Auto-scroll toggle
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(
                'Ikuti Teks Otomatis',
                style: theme.textTheme.titleSmall,
              ),
              subtitle: Text(
                'Gulir layar otomatis mengikuti paragraf yang sedang dibacakan.',
                style: theme.textTheme.bodySmall,
              ),
              value: settings.autoScrollEnabled,
              onChanged: (bool enabled) {
                ref
                    .read(settingsControllerProvider.notifier)
                    .updateAutoScroll(enabled);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ThemeSwatchCard extends StatelessWidget {
  const _ThemeSwatchCard({
    required this.label,
    required this.swatch,
    required this.selected,
    required this.accentBorderColor,
    required this.onTap,
  });

  final String label;
  final ReaderColors swatch;
  final bool selected;
  final Color accentBorderColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: 'Tema $label',
      child: Material(
        color: swatch.canvasBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? accentBorderColor : swatch.divider,
            width: selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  'Aa',
                  style: TextStyle(
                    fontFamily: AppTypography.readingFontFamily,
                    fontFamilyFallback: AppTypography.readingFontFallback,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: swatch.primaryText,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (selected) ...<Widget>[
                      Icon(
                        Icons.check_circle_rounded,
                        size: 13,
                        color: accentBorderColor,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppTypography.uiFontFamily,
                          fontSize: 12,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: swatch.secondaryText,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
