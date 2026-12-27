import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:narra/core/services/secure_storage_service.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/narration/data/android_tts_adapter.dart';
import 'package:narra/features/narration/data/audio_clip_player.dart';
import 'package:narra/features/narration/data/gemini_tts_service.dart';
import 'package:narra/features/narration/data/hybrid_tts_adapter.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/settings/data/settings_repository.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:narra/features/settings/presentation/settings_controller.dart';

/// Shared provider for the optional Gemini Natural TTS synthesizer and its
/// local WAV audio cache.
final Provider<GeminiTtsService> geminiTtsServiceProvider =
    Provider<GeminiTtsService>((ref) {
      final SecureStorageService secureStorage = ref.watch(
        secureStorageServiceProvider,
      );
      final FileVaultService fileVault = ref.watch(fileVaultServiceProvider);
      final GeminiTtsService service = GeminiTtsService(
        secureStorage: secureStorage,
        fileVaultService: fileVault,
      );
      ref.onDispose(service.dispose);
      return service;
    });

/// Shared provider for the active [TtsAdapter] implementation.
///
/// Uses [HybridTtsAdapter] so optional Gemini Natural TTS works seamlessly with
/// automatic offline fallback to [AndroidTtsAdapter]. Overridden in unit tests
/// with a deterministic fake adapter.
final Provider<TtsAdapter> ttsAdapterProvider = Provider<TtsAdapter>((ref) {
  final AndroidTtsAdapter androidTts = AndroidTtsAdapter();
  final GeminiTtsService geminiTts = ref.watch(geminiTtsServiceProvider);
  final AudioplayersClipPlayer audioPlayer = AudioplayersClipPlayer();
  final HybridTtsAdapter adapter = HybridTtsAdapter(
    androidTts: androidTts,
    geminiTtsService: geminiTts,
    audioPlayer: audioPlayer,
    loadSettings: () async {
      final UserSettings? current = ref
          .read(settingsControllerProvider)
          .valueOrNull;
      if (current != null) return current;
      try {
        return await ref.read(settingsRepositoryProvider).loadSettings();
      } catch (_) {
        return UserSettings.defaults();
      }
    },
  );
  ref.onDispose(() {
    adapter.dispose();
  });
  return adapter;
});
