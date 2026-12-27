import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/app/theme/app_theme.dart';
import 'package:narra/app/theme/app_typography.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/error_mapper.dart';
import 'package:narra/core/services/secure_storage_service.dart';
import 'package:narra/features/narration/data/tts_voice_formatter.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:narra/features/settings/presentation/settings_controller.dart';
import 'package:narra/shared/widgets/state_views.dart';

/// User preferences screen covering TTS narration, Adaptive Pacing, app and
/// reader appearance, cache management, and offline privacy disclosure
/// (PRD Sections 5.6, 11.2 & 12.6).
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<UserSettings> settingsAsync = ref.watch(
      settingsControllerProvider,
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: settingsAsync.when(
        loading: () => const NarraLoadingView(
          message: 'Memuat pengaturan...',
        ),
        error: (Object error, StackTrace stackTrace) =>
            NarraErrorView.fromUserFacingError(
              ErrorMapper.toUserFacingError(error),
              onRetry: () => ref.invalidate(settingsControllerProvider),
            ),
        data: (UserSettings settings) => _SettingsBody(settings: settings),
      ),
    );
  }
}

class _SettingsBody extends ConsumerWidget {
  const _SettingsBody({required this.settings});

  final UserSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final SettingsController controller = ref.read(
      settingsControllerProvider.notifier,
    );
    final AsyncValue<List<TtsVoiceInfo>> voicesAsync = ref.watch(
      availableVoicesProvider,
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: <Widget>[
        _SectionHeader(title: 'Narasi & Adaptive Pacing'),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              children: <Widget>[
                // Base speed
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          'Kecepatan Dasar Narasi',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${settings.baseRate.toStringAsFixed(2)}x',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                Slider(
                  value: AppLimits.clampBaseRate(settings.baseRate),
                  min: AppLimits.minBaseRate,
                  max: AppLimits.maxBaseRate,
                  divisions: 30,
                  label: '${settings.baseRate.toStringAsFixed(2)}x',
                  onChanged: (double value) {
                    final double snapped = (value * 20).round() / 20.0;
                    controller.updateBaseRate(snapped);
                  },
                ),
                const Divider(indent: 16, endIndent: 16),

                // Adaptive pacing toggle
                SwitchListTile(
                  title: Text(
                    'Adaptive Pacing',
                    style: theme.textTheme.titleSmall,
                  ),
                  subtitle: Text(
                    'Menyesuaikan tempo dan jeda antarparagraf secara lokal berdasarkan konteks cerita. Ini adalah adaptasi tempo, bukan voice acting emosional.',
                    style: theme.textTheme.bodySmall,
                  ),
                  value: settings.adaptivePacingEnabled,
                  onChanged: (bool value) =>
                      controller.updateAdaptivePacing(value),
                ),
                const Divider(indent: 16, endIndent: 16),

                // Footnote narration toggle
                SwitchListTile(
                  key: const Key('read_footnotes_aloud_switch'),
                  title: Text(
                    'Bacakan Catatan Kaki (Footnote)',
                    style: theme.textTheme.titleSmall,
                  ),
                  subtitle: Text(
                    'Membacakan arti istilah atau catatan kaki di bagian bawah halaman novel dengan pengantar lembut saat narasi berjalan.',
                    style: theme.textTheme.bodySmall,
                  ),
                  value: settings.readFootnotesAloud,
                  onChanged: (bool value) =>
                      controller.updateReadFootnotesAloud(value),
                ),
                const Divider(indent: 16, endIndent: 16),

                // Natural offline Android TTS prosody toggle
                SwitchListTile(
                  key: const Key('natural_offline_prosody_switch'),
                  title: Text(
                    'Prosody Alami (Android TTS)',
                    style: theme.textTheme.titleSmall,
                  ),
                  subtitle: Text(
                    'Otomatis memilih suara neural sesuai bahasa buku dengan jeda napas & intonasi kalimat halus. 100% offline tanpa batas kuota.',
                    style: theme.textTheme.bodySmall,
                  ),
                  value: settings.naturalOfflineProsody,
                  onChanged: (bool value) =>
                      controller.updateNaturalOfflineProsody(value),
                ),
                const Divider(indent: 16, endIndent: 16),

                // Device TTS voice selector
                ListTile(
                  leading: const Icon(Icons.record_voice_over_outlined),
                  title: Text(
                    'Suara TTS Perangkat',
                    style: theme.textTheme.titleSmall,
                  ),
                  subtitle: voicesAsync.when(
                    loading: () => const Text('Memeriksa suara perangkat...'),
                    error: (_, _) => Text(
                      settings.selectedVoice != null
                          ? TtsVoiceFormatter.formatVoiceName(
                              settings.selectedVoice!,
                            )
                          : 'Default Otomatis (Sesuai Bahasa Buku)',
                    ),
                    data: (List<TtsVoiceInfo> voices) {
                      if (voices.isEmpty) {
                        return Text(
                          settings.selectedVoice != null
                              ? TtsVoiceFormatter.formatVoiceName(
                                  settings.selectedVoice!,
                                )
                              : 'Default Otomatis (Sesuai Bahasa Buku)',
                        );
                      }
                      final String? selected = settings.selectedVoice;
                      if (selected == null) {
                        return Text(
                          'Default Otomatis (${voices.length} suara tersedia)',
                        );
                      }
                      return Text(
                        TtsVoiceFormatter.formatVoiceName(
                          selected,
                          availableVoices: voices,
                        ),
                      );
                    },
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _openVoicePicker(
                    context,
                    ref,
                    voicesAsync.valueOrNull ?? const <TtsVoiceInfo>[],
                  ),
                ),
                const Divider(indent: 16, endIndent: 16),

                // Pitch slider
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text('Pitch Suara', style: theme.textTheme.titleSmall),
                            const SizedBox(height: 2),
                            Text(
                              'Bergantung pada dukungan engine TTS perangkat.',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        settings.pitch.toStringAsFixed(2),
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                Slider(
                  value: AppLimits.clampPitch(settings.pitch),
                  min: AppLimits.minPitch,
                  max: AppLimits.maxPitch,
                  divisions: 30,
                  label: settings.pitch.toStringAsFixed(2),
                  onChanged: (double value) {
                    final double snapped = (value * 20).round() / 20.0;
                    controller.updatePitch(snapped);
                  },
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 22),
        _SectionHeader(title: 'Tampilan & Membaca'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('Tema Aplikasi', style: theme.textTheme.titleSmall),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<AppThemeMode>(
                    showSelectedIcon: false,
                    segments: const <ButtonSegment<AppThemeMode>>[
                      ButtonSegment<AppThemeMode>(
                        value: AppThemeMode.dark,
                        label: Text(
                          'Dark',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        icon: Icon(Icons.dark_mode_outlined, size: 16),
                      ),
                      ButtonSegment<AppThemeMode>(
                        value: AppThemeMode.light,
                        label: Text(
                          'Light',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        icon: Icon(Icons.light_mode_outlined, size: 16),
                      ),
                      ButtonSegment<AppThemeMode>(
                        value: AppThemeMode.system,
                        label: Text(
                          'System',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        icon: Icon(Icons.brightness_auto_outlined, size: 16),
                      ),
                    ],
                    selected: <AppThemeMode>{settings.appTheme},
                    onSelectionChanged: (Set<AppThemeMode> selection) {
                      if (selection.isNotEmpty) {
                        controller.updateAppTheme(selection.first);
                      }
                    },
                  ),
                ),
                const SizedBox(height: 18),
                const Divider(),
                const SizedBox(height: 14),

                // Reader theme (Dark / Light / Sepia)
                Text('Tema Halaman Reader', style: theme.textTheme.titleSmall),
                const SizedBox(height: 10),
                Row(
                  children: ReaderThemeMode.values.map((ReaderThemeMode mode) {
                    final ReaderColors colors = ReaderColors.forMode(mode);
                    final bool selected = settings.readerTheme == mode;
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: mode == ReaderThemeMode.values.last ? 0 : 8,
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => controller.updateReaderTheme(mode),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              vertical: 12,
                              horizontal: 8,
                            ),
                            decoration: BoxDecoration(
                              color: colors.canvasBackground,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: selected
                                    ? theme.colorScheme.primary
                                    : colors.divider,
                                width: selected ? 2 : 1,
                              ),
                            ),
                            child: Column(
                              children: <Widget>[
                                Text(
                                  'Aa',
                                  style: AppTypography.readingBody(
                                    fontSize: 18,
                                    color: colors.primaryText,
                                    fontWeight: FontWeight.w600,
                                    height: 1.2,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  mode.displayLabel,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.secondaryText,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(growable: false),
                ),
                const SizedBox(height: 18),
                const Divider(),
                const SizedBox(height: 14),

                // Font size slider + live serif preview
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'Ukuran Teks Default',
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
                Slider(
                  value: AppLimits.clampFontSize(settings.fontSize),
                  min: AppLimits.minFontSize,
                  max: AppLimits.maxFontSize,
                  divisions: (AppLimits.maxFontSize - AppLimits.minFontSize)
                      .round(),
                  label: '${settings.fontSize.round()} pt',
                  onChanged: (double value) =>
                      controller.updateFontSize(value.roundToDouble()),
                ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: ReaderColors.forMode(
                      settings.readerTheme,
                    ).canvasBackground,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: ReaderColors.forMode(settings.readerTheme).divider,
                    ),
                  ),
                  child: Text(
                    'Every story has its own rhythm — sesuaikan ukuran huruf agar nyaman dibaca.',
                    style: AppTypography.readingBody(
                      fontSize: settings.fontSize,
                      color: ReaderColors.forMode(
                        settings.readerTheme,
                      ).primaryText,
                      height: 1.5,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Auto-scroll saat Narasi',
                    style: theme.textTheme.titleSmall,
                  ),
                  subtitle: Text(
                    'Menggulir teks secara otomatis mengikuti paragraf yang sedang dibacakan.',
                    style: theme.textTheme.bodySmall,
                  ),
                  value: settings.autoScrollEnabled,
                  onChanged: (bool value) =>
                      controller.updateAutoScroll(value),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 22),
        _SectionHeader(title: 'Analisis AI (Gemini, opsional)'),
        _GeminiAiSettingsCard(settings: settings),

        const SizedBox(height: 22),
        _SectionHeader(title: 'Cache & Penyimpanan Lokal'),
        Card(
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.audio_file_outlined,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Consumer(
                        builder: (
                          BuildContext context,
                          WidgetRef cacheRef,
                          Widget? _,
                        ) {
                          final int cachedBytes =
                              cacheRef
                                  .watch(geminiAudioCacheBytesProvider)
                                  .valueOrNull ??
                              0;
                          final String formattedMb = (cachedBytes / (1024 * 1024))
                              .toStringAsFixed(2);
                          return Text(
                            key: const Key('gemini_audio_cache_size'),
                            'Audio Gemini offline tersimpan: $formattedMb MB',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(indent: 16, endIndent: 16),
              ListTile(
                leading: const Icon(Icons.cleaning_services_outlined),
                title: Text(
                  'Hapus Cache Analisis Pacing',
                  style: theme.textTheme.titleSmall,
                ),
                subtitle: Text(
                  'Menghapus metadata pacing dan audio Gemini offline tersimpan agar dapat dianalisis ulang. Buku dan progres membaca tidak akan terhapus.',
                  style: theme.textTheme.bodySmall,
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _confirmClearCache(context, ref),
              ),
            ],
          ),
        ),

        const SizedBox(height: 22),
        _SectionHeader(title: 'Privasi & Pemrosesan Teks'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.shield_outlined,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Local-First & Offline by Default',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '• Semua file PDF, teks hasil ekstraksi, bookmark, dan progres membaca disimpan secara lokal di perangkat Anda tanpa akun atau unggahan otomatis.\n'
                  '• Adaptive Pacing lokal (rule-based) menganalisis konteks paragraf langsung di perangkat tanpa koneksi internet.\n'
                  '• Narasi suara dijalankan oleh mesin Text-to-Speech yang terpasang pada perangkat Android Anda.\n'
                  '• Menghapus buku dari Library hanya menghapus data di dalam NARRA dan tidak menghapus file PDF asli pada penyimpanan perangkat.',
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.55),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openVoicePicker(
    BuildContext context,
    WidgetRef ref,
    List<TtsVoiceInfo> voices,
  ) async {
    final SettingsController controller = ref.read(
      settingsControllerProvider.notifier,
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext sheetContext) {
        return _VoicePickerSheet(
          voices: voices,
          selectedVoiceName: settings.selectedVoice,
          onSelect: (String? voiceName) async {
            await controller.updateSelectedVoice(voiceName);
            if (sheetContext.mounted) {
              Navigator.of(sheetContext).pop();
            }
          },
        );
      },
    );
  }

  Future<void> _confirmClearCache(BuildContext context, WidgetRef ref) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('Hapus Cache Analisis?'),
        content: const Text(
          'Semua metadata Adaptive Pacing yang tersimpan di cache lokal akan dihapus dan dihitung ulang secara otomatis saat buku dibaca. Buku, bookmark, dan progres Anda tetap aman.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Hapus Cache'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      final int deletedCount = await ref
          .read(settingsControllerProvider.notifier)
          .clearAnalysisCache();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            deletedCount > 0
                ? 'Berhasil menghapus $deletedCount entri cache analisis pacing.'
                : 'Cache analisis pacing sudah kosong.',
          ),
        ),
      );
    } catch (error) {
      if (!context.mounted) return;
      final UserFacingError mapped = ErrorMapper.toUserFacingError(error);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(mapped.fullDescription)),
      );
    }
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}

class _GeminiAiSettingsCard extends ConsumerStatefulWidget {
  const _GeminiAiSettingsCard({required this.settings});

  final UserSettings settings;

  @override
  ConsumerState<_GeminiAiSettingsCard> createState() =>
      _GeminiAiSettingsCardState();
}

class _GeminiAiSettingsCardState extends ConsumerState<_GeminiAiSettingsCard> {
  final TextEditingController _apiKeyController = TextEditingController();
  bool _obscureApiKey = true;
  bool _busy = false;
  bool _isEditingNewKey = false;
  bool _isTestingConnection = false;
  String? _revealedKey;
  Timer? _autoHideTimer;
  GeminiConnectionResult? _connectionResult;

  @override
  void dispose() {
    _autoHideTimer?.cancel();
    _apiKeyController.dispose();
    super.dispose();
  }

  void _hideRevealedKey() {
    _autoHideTimer?.cancel();
    _autoHideTimer = null;
    if (_revealedKey != null && mounted) {
      setState(() => _revealedKey = null);
    } else {
      _revealedKey = null;
    }
  }

  void _showRevealedKeyTemporarily(String rawKey) {
    _autoHideTimer?.cancel();
    setState(() => _revealedKey = rawKey);
    _autoHideTimer = Timer(const Duration(seconds: 30), _hideRevealedKey);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final UserSettings settings = widget.settings;
    final AsyncValue<bool> hasKeyAsync = ref.watch(hasGeminiApiKeyProvider);
    final bool hasKey = hasKeyAsync.valueOrNull ?? false;
    final String? maskedKey = ref.watch(maskedGeminiApiKeyProvider).valueOrNull;
    final bool hasPin = ref.watch(hasApiKeyPinProvider).valueOrNull ?? false;

    final String statusText;
    final IconData statusIcon;
    final Color statusColor;
    final bool anyGeminiFeatureEnabled =
        settings.aiAnalysisEnabled || settings.useGeminiTts;
    if (hasKey && anyGeminiFeatureEnabled && settings.aiConsentAccepted) {
      statusText =
          'API key tersimpan aman • Layanan Gemini aktif (otomatis fallback ke mode offline jika tanpa internet/kuota habis).';
      statusIcon = Icons.verified_user_outlined;
      statusColor = theme.colorScheme.primary;
    } else if (hasKey) {
      statusText =
          'API key tersimpan aman di perangkat • Layanan Gemini nonaktif (menggunakan pacing & TTS offline).';
      statusIcon = Icons.key_outlined;
      statusColor = theme.colorScheme.onSurfaceVariant;
    } else if (anyGeminiFeatureEnabled) {
      statusText =
          'API key belum tersimpan • Simpan Gemini API key di bawah untuk mengaktifkan fitur Gemini. Sementara ini NARRA memakai mode offline.';
      statusIcon = Icons.info_outline_rounded;
      statusColor = theme.colorScheme.tertiary;
    } else {
      statusText =
          'API key belum tersimpan • Menggunakan pacing offline (rule-based) & Android TTS.';
      statusIcon = Icons.cloud_off_outlined;
      statusColor = theme.colorScheme.onSurfaceVariant;
    }

    final GeminiVoiceOption activeGeminiVoice = AppLimits.geminiTtsVoices
        .firstWhere(
          (GeminiVoiceOption option) =>
              option.name.toLowerCase() ==
              settings.geminiVoiceName.trim().toLowerCase(),
          orElse: () => AppLimits.geminiTtsVoices.first,
        );

    final bool showSavedKeyBox = hasKey && !_isEditingNewKey;

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SwitchListTile(
              key: const Key('ai_analysis_switch'),
              title: Text(
                'Aktifkan Analisis AI (Gemini)',
                style: theme.textTheme.titleSmall,
              ),
              subtitle: Text(
                'Opsional (BYOK): kirim potongan beberapa paragraf ke Google Gemini API untuk membantu klasifikasi tempo. Tanpa internet atau API key, NARRA otomatis memakai pacing offline (rule-based).',
                style: theme.textTheme.bodySmall,
              ),
              value: settings.aiAnalysisEnabled,
              onChanged: _busy
                  ? null
                  : (bool value) => _onToggleAiAnalysis(value),
            ),
            const Divider(indent: 16, endIndent: 16),
            SwitchListTile(
              key: const Key('gemini_tts_switch'),
              title: Text(
                'Suara Narator Natural (Gemini TTS)',
                style: theme.textTheme.titleSmall,
              ),
              subtitle: Text(
                'Mode Hemat Kuota (batch hingga ${AppLimits.geminiTtsBatchMaxSegments} paragraf/request) & Putar Ulang 100% Offline untuk bagian tersimpan. Jika offline atau kuota habis, otomatis beralih ke Android TTS alami.',
                style: theme.textTheme.bodySmall,
              ),
              value: settings.useGeminiTts,
              onChanged: _busy
                  ? null
                  : (bool value) => _onToggleGeminiTts(value, hasKey: hasKey),
            ),
            ListTile(
              key: const Key('gemini_voice_picker_tile'),
              leading: const Icon(Icons.graphic_eq_rounded),
              title: Text(
                'Karakter Suara Gemini',
                style: theme.textTheme.titleSmall,
              ),
              subtitle: Text(
                '${activeGeminiVoice.name} · ${activeGeminiVoice.description}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _busy
                  ? null
                  : () => _openGeminiVoicePicker(activeGeminiVoice.name),
            ),
            const Divider(indent: 16, endIndent: 16),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(statusIcon, size: 18, color: statusColor),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          key: const Key('ai_api_key_status'),
                          hasKeyAsync.isLoading
                              ? 'Memeriksa status Gemini API key...'
                              : statusText,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: statusColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (showSavedKeyBox) ...<Widget>[
                    Container(
                      key: const Key('saved_api_key_box'),
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: theme.colorScheme.outline.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            hasPin
                                ? Icons.lock_outline_rounded
                                : Icons.vpn_key_outlined,
                            size: 20,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  _revealedKey != null
                                      ? 'Gemini API Key (terbuka sementara 30 dtk)'
                                      : (hasPin
                                            ? 'Gemini API Key tersimpan (dilindungi PIN)'
                                            : 'Gemini API Key tersimpan'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  key: const Key('saved_api_key_value'),
                                  _revealedKey ?? maskedKey ?? '••••••••••••',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            key: const Key('saved_api_key_eye_button'),
                            tooltip: _revealedKey != null
                                ? 'Sembunyikan API key'
                                : 'Lihat API key (dengan PIN)',
                            onPressed: _busy
                                ? null
                                : () => _onToggleRevealSavedKey(hasPin: hasPin),
                            icon: Icon(
                              _revealedKey != null
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              size: 20,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        FilledButton.tonalIcon(
                          key: const Key('ai_test_connection_button'),
                          onPressed: (_busy || _isTestingConnection)
                              ? null
                              : _onTestGeminiConnection,
                          icon: _isTestingConnection
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.wifi_tethering_rounded, size: 18),
                          label: Text(
                            _isTestingConnection
                                ? 'Menguji...'
                                : 'Uji Koneksi Gemini',
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const Key('ai_api_key_change_button'),
                          onPressed: _busy
                              ? null
                              : () {
                                  _hideRevealedKey();
                                  setState(() {
                                    _isEditingNewKey = true;
                                    _connectionResult = null;
                                  });
                                },
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: const Text('Ganti Key'),
                        ),
                        OutlinedButton.icon(
                          key: const Key('ai_api_key_remove_button'),
                          onPressed: _busy ? null : _onRemoveApiKey,
                          icon: const Icon(Icons.delete_outline, size: 18),
                          label: const Text('Hapus Key'),
                        ),
                      ],
                    ),
                    if (_connectionResult != null) ...<Widget>[
                      const SizedBox(height: 10),
                      _ConnectionResultBanner(result: _connectionResult!),
                    ],
                  ] else ...<Widget>[
                    TextField(
                      key: const Key('ai_api_key_field'),
                      controller: _apiKeyController,
                      obscureText: _obscureApiKey,
                      autocorrect: false,
                      enableSuggestions: false,
                      enabled: !_busy,
                      decoration: InputDecoration(
                        labelText: 'Gemini API Key (BYOK)',
                        hintText: hasKey
                            ? 'Masukkan API key baru untuk mengganti'
                            : 'Tempel Gemini API key Anda',
                        helperText:
                            'Disimpan hanya di secure storage terenkripsi perangkat, tidak di SQLite atau log.',
                        helperMaxLines: 2,
                        prefixIcon: const Icon(Icons.vpn_key_outlined, size: 20),
                        suffixIcon: IconButton(
                          tooltip: _obscureApiKey
                              ? 'Tampilkan API key'
                              : 'Sembunyikan API key',
                          onPressed: () {
                            setState(() => _obscureApiKey = !_obscureApiKey);
                          },
                          icon: Icon(
                            _obscureApiKey
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: <Widget>[
                        FilledButton.icon(
                          key: const Key('ai_api_key_save_button'),
                          onPressed: _busy ? null : _onSaveApiKey,
                          icon: const Icon(Icons.save_outlined, size: 18),
                          label: const Text('Simpan Key'),
                        ),
                        if (_isEditingNewKey)
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () {
                                    _apiKeyController.clear();
                                    setState(() => _isEditingNewKey = false);
                                  },
                            child: const Text('Batal'),
                          )
                        else
                          OutlinedButton.icon(
                            key: const Key('ai_api_key_remove_button'),
                            onPressed: (!_busy && hasKey)
                                ? _onRemoveApiKey
                                : null,
                            icon: const Icon(Icons.delete_outline, size: 18),
                            label: const Text('Hapus Key'),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: theme.colorScheme.primary.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.lightbulb_outline_rounded,
                          size: 18,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            key: const Key('ai_api_key_guide'),
                            'Dapatkan API key gratis di Google AI Studio: aistudio.google.com/apikey',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurface,
                              height: 1.4,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Salin tautan Google AI Studio',
                          visualDensity: VisualDensity.compact,
                          onPressed: _onCopyApiKeyGuideUrl,
                          icon: Icon(
                            Icons.copy_rounded,
                            size: 18,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Catatan: Tanpa koneksi internet, tanpa API key, atau saat kuota API habis, NARRA otomatis kembali ke Adaptive Pacing lokal (rule-based) agar narasi tidak berhenti.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _onToggleAiAnalysis(bool enable) async {
    final SettingsController controller = ref.read(
      settingsControllerProvider.notifier,
    );

    if (!enable) {
      await _runGuarded(() => controller.updateAiAnalysis(false));
      return;
    }

    if (widget.settings.aiConsentAccepted) {
      await _runGuarded(() => controller.updateAiAnalysis(true));
      return;
    }

    final bool accepted = await _showGeminiConsentDialog();
    if (accepted && mounted) {
      await _runGuarded(() => controller.acceptAiConsent(enableAi: true));
    }
  }

  Future<void> _onToggleGeminiTts(bool enable, {required bool hasKey}) async {
    final SettingsController controller = ref.read(
      settingsControllerProvider.notifier,
    );

    if (!enable) {
      await _runGuarded(() => controller.updateUseGeminiTts(false));
      return;
    }

    if (widget.settings.aiConsentAccepted) {
      await _runGuarded(() => controller.updateUseGeminiTts(true));
    } else {
      final bool accepted = await _showGeminiConsentDialog();
      if (!accepted || !mounted) return;
      await _runGuarded(
        () => controller.acceptAiConsent(enableGeminiTts: true),
      );
    }

    if (!hasKey && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Simpan Gemini API key agar Suara Narator Natural aktif. Tanpa key, NARRA otomatis memakai Android TTS offline.',
          ),
        ),
      );
    }
  }

  Future<bool> _showGeminiConsentDialog() async {
    final bool? accepted = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('Persetujuan Analisis AI (Gemini)'),
        content: const SingleChildScrollView(
          child: Text(
            'Jika fitur Gemini (Analisis Pacing AI dan/atau Suara Narator Natural) diaktifkan, potongan teks buku (beberapa paragraf yang sedang dibaca, bukan seluruh buku) akan dikirim ke layanan pihak ketiga Google Gemini API menggunakan API key milik Anda.\n\n'
            '• Teks yang dikirim diproses oleh Google sebagai penyedia pihak ketiga sesuai kebijakan layanan Gemini.\n'
            '• Pengiriman hanya terjadi setelah Anda menyetujui dialog ini dan menyimpan Gemini API key.\n'
            '• API key disimpan secara terenkripsi di perangkat (secure storage) dan tidak dimasukkan ke database lokal.\n'
            '• Fitur ini sepenuhnya opsional: tanpa internet, persetujuan, atau API key, NARRA tetap menggunakan Adaptive Pacing lokal (rule-based) dan Android TTS secara offline.',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Setuju & Aktifkan'),
          ),
        ],
      ),
    );
    return accepted == true;
  }

  Future<void> _openGeminiVoicePicker(String currentVoiceName) async {
    final SettingsController controller = ref.read(
      settingsControllerProvider.notifier,
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext sheetContext) {
        final ThemeData theme = Theme.of(sheetContext);
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.72,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Pilih Karakter Suara Gemini',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Suara narator natural digunakan saat Gemini TTS aktif dan terhubung ke internet; jika offline otomatis kembali ke Android TTS.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const Divider(),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: AppLimits.geminiTtsVoices
                      .map((GeminiVoiceOption option) {
                        final bool isSelected =
                            option.name.toLowerCase() ==
                            currentVoiceName.toLowerCase();
                        return ListTile(
                          leading: Icon(
                            isSelected
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded,
                            color: isSelected
                                ? theme.colorScheme.primary
                                : null,
                          ),
                          title: Text(option.name),
                          subtitle: Text(option.description),
                          onTap: () async {
                            await controller.updateGeminiVoiceName(option.name);
                            if (sheetContext.mounted) {
                              Navigator.of(sheetContext).pop();
                            }
                          },
                        );
                      })
                      .toList(growable: false),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _onCopyApiKeyGuideUrl() async {
    await Clipboard.setData(
      const ClipboardData(text: 'https://aistudio.google.com/apikey'),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Tautan disalin: aistudio.google.com/apikey'),
      ),
    );
  }

  Future<void> _onToggleRevealSavedKey({required bool hasPin}) async {
    if (_revealedKey != null) {
      _hideRevealedKey();
      return;
    }
    if (!hasPin) {
      await _openCreatePinAndRevealDialog();
    } else {
      await _openVerifyPinAndRevealDialog();
    }
  }

  Future<void> _openCreatePinAndRevealDialog() async {
    final SettingsController controller = ref.read(
      settingsControllerProvider.notifier,
    );
    final String? createdPin = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) => const _CreateApiKeyPinDialog(),
    );
    if (createdPin == null || !mounted) return;

    String? revealed;
    final bool ok = await _runGuarded(() async {
      await controller.setApiKeyPin(createdPin);
      revealed = await controller.verifyAndRevealApiKey(createdPin);
    });
    if (ok && revealed != null && mounted) {
      _showRevealedKeyTemporarily(revealed!);
    }
  }

  Future<void> _openVerifyPinAndRevealDialog() async {
    final SettingsController controller = ref.read(
      settingsControllerProvider.notifier,
    );
    final ({String? revealedKey, bool resetRequested})? outcome =
        await showDialog<({String? revealedKey, bool resetRequested})>(
          context: context,
          builder: (BuildContext dialogContext) => _VerifyApiKeyPinDialog(
            onVerify: (String pin) => controller.verifyAndRevealApiKey(pin),
          ),
        );
    if (outcome == null || !mounted) return;

    if (outcome.resetRequested) {
      final bool resetOk = await _runGuarded(controller.resetApiKeyAndPin);
      if (resetOk && mounted) {
        _hideRevealedKey();
        _apiKeyController.clear();
        setState(() {
          _isEditingNewKey = false;
          _connectionResult = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'API key dan PIN privasi dihapus. Anda dapat memasukkan API key baru kapan saja.',
            ),
          ),
        );
      }
      return;
    }

    if (outcome.revealedKey != null) {
      _showRevealedKeyTemporarily(outcome.revealedKey!);
    }
  }

  Future<void> _onTestGeminiConnection() async {
    setState(() {
      _isTestingConnection = true;
      _connectionResult = null;
    });
    try {
      final GeminiConnectionResult result = await ref
          .read(settingsControllerProvider.notifier)
          .testGeminiConnection();
      if (!mounted) return;
      setState(() => _connectionResult = result);
    } finally {
      if (mounted) {
        setState(() => _isTestingConnection = false);
      }
    }
  }

  Future<void> _onSaveApiKey() async {
    final String trimmed = _apiKeyController.text.trim();
    if (trimmed.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Masukkan Gemini API key terlebih dahulu.'),
        ),
      );
      return;
    }

    final SettingsController controller = ref.read(
      settingsControllerProvider.notifier,
    );
    final bool saved = await _runGuarded(
      () => controller.saveGeminiApiKey(trimmed),
    );
    if (!saved || !mounted) return;
    _apiKeyController.clear();
    _hideRevealedKey();
    setState(() {
      _isEditingNewKey = false;
      _connectionResult = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Gemini API key disimpan secara aman di perangkat.'),
      ),
    );
  }

  Future<void> _onRemoveApiKey() async {
    final SettingsController controller = ref.read(
      settingsControllerProvider.notifier,
    );
    final bool removed = await _runGuarded(controller.clearGeminiApiKey);
    if (!removed || !mounted) return;
    _apiKeyController.clear();
    _hideRevealedKey();
    setState(() {
      _isEditingNewKey = false;
      _connectionResult = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Gemini API key dihapus. NARRA menggunakan pacing offline (rule-based).',
        ),
      ),
    );
  }

  Future<bool> _runGuarded(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      return true;
    } catch (error) {
      if (mounted) {
        final UserFacingError mapped = ErrorMapper.toUserFacingError(error);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(mapped.fullDescription)),
        );
      }
      return false;
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }
}

class _ConnectionResultBanner extends StatelessWidget {
  const _ConnectionResultBanner({required this.result});

  final GeminiConnectionResult result;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color accent = result.isOk
        ? theme.colorScheme.primary
        : (result.status == GeminiConnectionStatus.quotaExceeded
              ? theme.colorScheme.tertiary
              : theme.colorScheme.error);
    final IconData icon = result.isOk
        ? Icons.check_circle_outline_rounded
        : (result.status == GeminiConnectionStatus.networkError
              ? Icons.wifi_off_rounded
              : Icons.error_outline_rounded);

    return Container(
      key: const Key('ai_connection_result'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 18, color: accent),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              result.message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CreateApiKeyPinDialog extends StatefulWidget {
  const _CreateApiKeyPinDialog();

  @override
  State<_CreateApiKeyPinDialog> createState() => _CreateApiKeyPinDialogState();
}

class _CreateApiKeyPinDialogState extends State<_CreateApiKeyPinDialog> {
  final TextEditingController _pinController = TextEditingController();
  final TextEditingController _confirmController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _pinController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  void _submit() {
    final String pin = _pinController.text.trim();
    final String confirm = _confirmController.text.trim();
    if (pin.length < SecureStorageService.minPinLength) {
      setState(
        () => _errorText =
            'PIN / kata sandi minimal ${SecureStorageService.minPinLength} karakter.',
      );
      return;
    }
    if (pin != confirm) {
      setState(() => _errorText = 'Konfirmasi PIN / kata sandi tidak cocok.');
      return;
    }
    Navigator.of(context).pop(pin);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Buat Kata Sandi / PIN Privasi'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Lindungi tampilan Gemini API key Anda dengan PIN atau kata sandi (minimal ${SecureStorageService.minPinLength} karakter).',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('create_pin_field'),
              controller: _pinController,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Kata Sandi / PIN Baru',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('confirm_pin_field'),
              controller: _confirmController,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Ulangi Kata Sandi / PIN',
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (_errorText != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _errorText!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('create_pin_submit_button'),
          onPressed: _submit,
          child: const Text('Simpan PIN & Lihat'),
        ),
      ],
    );
  }
}

class _VerifyApiKeyPinDialog extends StatefulWidget {
  const _VerifyApiKeyPinDialog({required this.onVerify});

  final Future<String?> Function(String pin) onVerify;

  @override
  State<_VerifyApiKeyPinDialog> createState() => _VerifyApiKeyPinDialogState();
}

class _VerifyApiKeyPinDialogState extends State<_VerifyApiKeyPinDialog> {
  final TextEditingController _pinController = TextEditingController();
  bool _checking = false;
  String? _errorText;

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final String pin = _pinController.text.trim();
    if (pin.isEmpty) {
      setState(() => _errorText = 'Masukkan PIN atau kata sandi Anda.');
      return;
    }
    setState(() {
      _checking = true;
      _errorText = null;
    });
    try {
      final String? key = await widget.onVerify(pin);
      if (!mounted) return;
      if (key == null) {
        setState(() {
          _checking = false;
          _errorText = 'PIN atau kata sandi salah. Coba lagi.';
        });
        return;
      }
      Navigator.of(context).pop((revealedKey: key, resetRequested: false));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _errorText = 'Gagal memverifikasi PIN. Coba lagi.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Masukkan Kata Sandi / PIN'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Verifikasi PIN privasi untuk menampilkan Gemini API key secara sementara.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('verify_pin_field'),
              controller: _pinController,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enabled: !_checking,
              decoration: const InputDecoration(
                labelText: 'Kata Sandi / PIN',
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (_errorText != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _errorText!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('forgot_pin_reset_button'),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  foregroundColor: theme.colorScheme.error,
                ),
                onPressed: _checking
                    ? null
                    : () => Navigator.of(
                        context,
                      ).pop((revealedKey: null, resetRequested: true)),
                child: const Text('Lupa PIN? Hapus Key & PIN'),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _checking ? null : () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('verify_pin_submit_button'),
          onPressed: _checking ? null : _submit,
          child: const Text('Buka'),
        ),
      ],
    );
  }
}

class _VoicePickerSheet extends StatefulWidget {
  const _VoicePickerSheet({
    required this.voices,
    required this.selectedVoiceName,
    required this.onSelect,
  });

  final List<TtsVoiceInfo> voices;
  final String? selectedVoiceName;
  final Future<void> Function(String? voiceName) onSelect;

  @override
  State<_VoicePickerSheet> createState() => _VoicePickerSheetState();
}

class _VoicePickerSheetState extends State<_VoicePickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<FormattedTtsVoice> sortedVoices =
        TtsVoiceFormatter.sortForPicker(widget.voices);
    final List<FormattedTtsVoice> filtered = _query.trim().isEmpty
        ? sortedVoices
        : sortedVoices
              .where((FormattedTtsVoice v) => v.matchesQuery(_query))
              .toList(growable: false);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.72,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('Pilih Suara TTS', style: theme.textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(
                  'Bahasa Indonesia dan Bahasa Inggris diurutkan teratas. Kualitas suara bergantung pada engine TTS di perangkat Android Anda.',
                  style: theme.textTheme.bodySmall,
                ),
                if (widget.voices.length > 6) ...<Widget>[
                  const SizedBox(height: 12),
                  TextField(
                    decoration: const InputDecoration(
                      hintText:
                          'Cari bahasa, lokal/online, atau kode (mis. Indonesia, Inggris)',
                      prefixIcon: Icon(Icons.search_rounded, size: 20),
                    ),
                    onChanged: (String value) {
                      setState(() => _query = value);
                    },
                  ),
                ],
              ],
            ),
          ),
          const Divider(),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: <Widget>[
                ListTile(
                  leading: Icon(
                    widget.selectedVoiceName == null
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded,
                    color: widget.selectedVoiceName == null
                        ? theme.colorScheme.primary
                        : null,
                  ),
                  title: const Text('Default Otomatis (Sesuai Bahasa Buku)'),
                  subtitle: const Text(
                    'Otomatis memilih suara neural terbaik sesuai bahasa buku',
                  ),
                  onTap: () => widget.onSelect(null),
                ),
                if (widget.voices.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      'Tidak ada daftar suara tambahan yang dilaporkan oleh engine TTS perangkat ini. NARRA akan menggunakan suara default sistem.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  )
                else if (filtered.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      'Tidak ada suara yang cocok dengan "$_query".',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  )
                else
                  ...filtered.map((FormattedTtsVoice item) {
                    final bool isSelected =
                        widget.selectedVoiceName == item.voice.name;
                    return ListTile(
                      leading: Icon(
                        isSelected
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded,
                        color: isSelected ? theme.colorScheme.primary : null,
                      ),
                      title: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (item.isRecommended) ...<Widget>[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary.withValues(
                                  alpha: 0.14,
                                ),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Rekomendasi',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      subtitle: Text(item.subtitle),
                      onTap: () => widget.onSelect(item.voice.name),
                    );
                  }),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
