import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:narra/core/services/secure_storage_service.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/narration/data/gemini_story_analyzer.dart';
import 'package:narra/features/narration/data/gemini_tts_service.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/data/tts_providers.dart';
import 'package:narra/features/settings/data/settings_repository.dart';
import 'package:narra/features/settings/domain/user_settings.dart';

export 'package:narra/features/narration/data/tts_adapter.dart'
    show TtsVoiceInfo, TtsVoiceRanker;

/// Result status returned by [SettingsController.testGeminiConnection].
enum GeminiConnectionStatus {
  ok,
  missingKey,
  invalidKey,
  quotaExceeded,
  networkError,
  serverError,
}

/// Non-sensitive result of testing connectivity to Google's Gemini API.
@immutable
class GeminiConnectionResult {
  const GeminiConnectionResult({
    required this.status,
    required this.message,
  });

  final GeminiConnectionStatus status;
  final String message;

  bool get isOk => status == GeminiConnectionStatus.ok;
}

/// Injectable HTTP client used for [SettingsController.testGeminiConnection]
/// so unit/widget tests can supply a `MockClient`.
final Provider<http.Client> geminiConnectionHttpClientProvider =
    Provider<http.Client>((ref) {
      final http.Client client = http.Client();
      ref.onDispose(client.close);
      return client;
    });

/// Monotonic revision bumped whenever cached narration analysis metadata is
/// cleared so active controllers drop stale in-memory metadata.
final StateProvider<int> analysisCacheRevisionProvider = StateProvider<int>(
  (ref) => 0,
);

/// Whether a user-provided Gemini API key is currently saved in encrypted
/// device storage (`flutter_secure_storage`). Never exposes the raw key and
/// safely falls back to `false` when secure storage is unavailable.
final FutureProvider<bool> hasGeminiApiKeyProvider = FutureProvider<bool>((
  ref,
) async {
  try {
    final SecureStorageService storage = ref.watch(
      secureStorageServiceProvider,
    );
    return await storage.hasGeminiApiKey();
  } catch (_) {
    return false;
  }
});

/// Masked preview of the stored Gemini API key (e.g. `AIza••••••••••wxyz`), or
/// `null` when no key is saved. Never exposes the raw key.
final FutureProvider<String?> maskedGeminiApiKeyProvider =
    FutureProvider<String?>((ref) async {
      try {
        final SecureStorageService storage = ref.watch(
          secureStorageServiceProvider,
        );
        return await storage.readGeminiApiKeyMasked();
      } catch (_) {
        return null;
      }
    });

/// Whether a privacy PIN/password has been configured to gate API key reveal.
final FutureProvider<bool> hasApiKeyPinProvider = FutureProvider<bool>((
  ref,
) async {
  try {
    final SecureStorageService storage = ref.watch(
      secureStorageServiceProvider,
    );
    return await storage.hasApiKeyPin();
  } catch (_) {
    return false;
  }
});

/// Total size in bytes of offline Gemini TTS audio clips persisted across all
/// books under `<appSupportDir>/gemini_audio/`. Falls back to `0` on error.
final FutureProvider<int> geminiAudioCacheBytesProvider = FutureProvider<int>((
  ref,
) async {
  try {
    final FileVaultService vault = ref.watch(fileVaultServiceProvider);
    return await vault.getTotalGeminiAudioBytes();
  } catch (_) {
    return 0;
  }
});

/// Fetches installed device TTS voices safely, falling back to an empty list
/// when the TTS engine is unavailable (e.g., unsupported platforms or missing
/// Android TTS engine).
final FutureProvider<List<TtsVoiceInfo>> availableVoicesProvider =
    FutureProvider<List<TtsVoiceInfo>>((ref) async {
      try {
        final TtsAdapter tts = ref.watch(ttsAdapterProvider);
        return await tts.getAvailableVoices();
      } catch (_) {
        return const <TtsVoiceInfo>[];
      }
    });

/// Riverpod v2 controller managing persistent local [UserSettings].
final AsyncNotifierProvider<SettingsController, UserSettings>
settingsControllerProvider =
    AsyncNotifierProvider<SettingsController, UserSettings>(
      SettingsController.new,
    );

class SettingsController extends AsyncNotifier<UserSettings> {
  Future<void> _writeChain = Future<void>.value();

  @override
  Future<UserSettings> build() async {
    return ref.watch(settingsRepositoryProvider).loadSettings();
  }

  Future<void> updateBaseRate(double rate) {
    final double clamped = AppLimits.clampBaseRate(rate);
    return _mutateSettings(
      (UserSettings current) => current.copyWith(baseRate: clamped),
    );
  }

  Future<void> updateAdaptivePacing(bool enabled) {
    return _mutateSettings(
      (UserSettings current) =>
          current.copyWith(adaptivePacingEnabled: enabled),
    );
  }

  Future<void> updateSelectedVoice(String? voice) {
    final String? normalized = voice?.trim().isEmpty == true
        ? null
        : voice?.trim();
    return _mutateSettings(
      (UserSettings current) => current.copyWith(selectedVoice: normalized),
    );
  }

  Future<void> updatePitch(double pitch) {
    final double clamped = AppLimits.clampPitch(pitch);
    return _mutateSettings(
      (UserSettings current) => current.copyWith(pitch: clamped),
    );
  }

  Future<void> updateAppTheme(AppThemeMode mode) {
    return _mutateSettings(
      (UserSettings current) => current.copyWith(appTheme: mode),
    );
  }

  Future<void> updateReaderTheme(ReaderThemeMode mode) {
    return _mutateSettings(
      (UserSettings current) => current.copyWith(readerTheme: mode),
    );
  }

  Future<void> updateFontSize(double fontSize) {
    final double clamped = AppLimits.clampFontSize(fontSize);
    return _mutateSettings(
      (UserSettings current) => current.copyWith(fontSize: clamped),
    );
  }

  Future<void> updateAutoScroll(bool enabled) {
    return _mutateSettings(
      (UserSettings current) => current.copyWith(autoScrollEnabled: enabled),
    );
  }

  /// Persists whether novel footnotes (`SegmentType.footnote`) are read aloud
  /// during continuous narration (SQLite v3 `read_footnotes_aloud`).
  Future<void> updateReadFootnotesAloud(bool enabled) {
    return _mutateSettings(
      (UserSettings current) => current.copyWith(readFootnotesAloud: enabled),
    );
  }

  /// Persists whether offline Android TTS uses sentence-level micro-prosody
  /// and auto-language neural voice selection (SQLite v4
  /// `natural_offline_prosody`).
  Future<void> updateNaturalOfflineProsody(bool enabled) {
    return _mutateSettings(
      (UserSettings current) =>
          current.copyWith(naturalOfflineProsody: enabled),
    );
  }

  /// Records explicit user consent to send limited book text excerpts to
  /// Google's Gemini API (PRD Section 12.5). Optionally enables AI analysis
  /// and/or Gemini Natural TTS in the same atomic write.
  Future<void> acceptAiConsent({
    bool enableAi = false,
    bool enableGeminiTts = false,
  }) async {
    await _mutateSettings(
      (UserSettings current) => current.copyWith(
        aiConsentAccepted: true,
        aiAnalysisEnabled: enableAi ? true : current.aiAnalysisEnabled,
        useGeminiTts: enableGeminiTts ? true : current.useGeminiTts,
      ),
    );
    if (enableAi) {
      ref.read(analysisCacheRevisionProvider.notifier).state++;
    }
  }

  /// Enables or disables optional Gemini AI pacing analysis.
  ///
  /// Enabling requires prior user consent ([UserSettings.aiConsentAccepted]);
  /// attempting to enable before consent is accepted keeps AI disabled.
  Future<void> updateAiAnalysis(bool enabled) async {
    bool becameEnabled = false;
    await _mutateSettings((UserSettings current) {
      if (enabled && !current.aiConsentAccepted) {
        return current.copyWith(aiAnalysisEnabled: false);
      }
      if (enabled && current.aiConsentAccepted) {
        becameEnabled = true;
      }
      return current.copyWith(aiAnalysisEnabled: enabled);
    });
    if (becameEnabled) {
      ref.read(analysisCacheRevisionProvider.notifier).state++;
    }
  }

  /// Enables or disables optional human-like Gemini Natural TTS narration.
  ///
  /// Enabling requires prior user consent ([UserSettings.aiConsentAccepted]);
  /// attempting to enable before consent is accepted keeps Gemini TTS disabled.
  Future<void> updateUseGeminiTts(bool enabled) {
    return _mutateSettings((UserSettings current) {
      if (enabled && !current.aiConsentAccepted) {
        return current.copyWith(useGeminiTts: false);
      }
      return current.copyWith(useGeminiTts: enabled);
    });
  }

  /// Persists the preferred prebuilt Gemini Natural TTS narrator voice name.
  Future<void> updateGeminiVoiceName(String voiceName) {
    final String normalized = AppLimits.normalizeGeminiVoiceName(voiceName);
    return _mutateSettings(
      (UserSettings current) => current.copyWith(geminiVoiceName: normalized),
    );
  }

  /// Saves the user-provided Gemini API key to encrypted secure storage only
  /// (never SQLite), resets any active Gemini TTS 429 cooldown, and refreshes
  /// key status providers.
  Future<void> saveGeminiApiKey(String apiKey) async {
    final SecureStorageService storage = ref.read(secureStorageServiceProvider);
    await storage.setGeminiApiKey(apiKey);
    try {
      ref.read(geminiTtsServiceProvider).resetCooldown();
    } catch (_) {}
    ref.invalidate(hasGeminiApiKeyProvider);
    ref.invalidate(maskedGeminiApiKeyProvider);
    ref.read(analysisCacheRevisionProvider.notifier).state++;
  }

  /// Deletes any stored Gemini API key from encrypted secure storage, resets
  /// Gemini TTS cooldown, and refreshes key status providers.
  Future<void> clearGeminiApiKey() async {
    final SecureStorageService storage = ref.read(secureStorageServiceProvider);
    await storage.deleteGeminiApiKey();
    try {
      ref.read(geminiTtsServiceProvider).resetCooldown();
    } catch (_) {}
    ref.invalidate(hasGeminiApiKeyProvider);
    ref.invalidate(maskedGeminiApiKeyProvider);
  }

  /// Stores a hashed privacy PIN/password (`>= 4` chars) in encrypted secure
  /// storage to guard API key reveal.
  Future<void> setApiKeyPin(String pin) async {
    final SecureStorageService storage = ref.read(secureStorageServiceProvider);
    await storage.saveApiKeyPin(pin);
    ref.invalidate(hasApiKeyPinProvider);
  }

  /// Verifies [pin] against the stored salted PIN hash and returns the raw
  /// Gemini API key ONLY when the PIN matches (otherwise returns `null`).
  Future<String?> verifyAndRevealApiKey(String pin) async {
    final SecureStorageService storage = ref.read(secureStorageServiceProvider);
    final bool valid = await storage.verifyApiKeyPin(pin);
    if (!valid) return null;
    return storage.getGeminiApiKey();
  }

  /// Safe recovery reset ("Lupa PIN?"): removes both the saved API key and the
  /// privacy PIN without ever revealing the previous key, and clears cooldown.
  Future<void> resetApiKeyAndPin() async {
    final SecureStorageService storage = ref.read(secureStorageServiceProvider);
    await storage.deleteGeminiApiKey();
    await storage.clearApiKeyPin();
    try {
      ref.read(geminiTtsServiceProvider).resetCooldown();
    } catch (_) {}
    ref.invalidate(hasGeminiApiKeyProvider);
    ref.invalidate(maskedGeminiApiKeyProvider);
    ref.invalidate(hasApiKeyPinProvider);
  }

  /// Verifies reachability, API key validity, and real `generateContent`
  /// execution against [GeminiStoryAnalyzer.defaultModel] (plus model
  /// availability of [GeminiTtsService.defaultModel] when Gemini TTS is
  /// enabled). Never logs or includes the API key in returned messages.
  Future<GeminiConnectionResult> testGeminiConnection() async {
    final SecureStorageService storage = ref.read(secureStorageServiceProvider);
    String? apiKey;
    try {
      apiKey = await storage.getGeminiApiKey();
    } catch (_) {
      return const GeminiConnectionResult(
        status: GeminiConnectionStatus.missingKey,
        message: 'Gagal membaca Gemini API key dari penyimpanan aman.',
      );
    }
    final String trimmedKey = apiKey?.trim() ?? '';
    if (trimmedKey.isEmpty) {
      return const GeminiConnectionResult(
        status: GeminiConnectionStatus.missingKey,
        message: 'Gemini API key belum tersimpan. Simpan API key terlebih dahulu.',
      );
    }

    final Uri generateUri = Uri.https(
      GeminiStoryAnalyzer.apiHost,
      '/v1beta/models/${GeminiStoryAnalyzer.defaultModel}:generateContent',
    );
    final http.Client client = ref.read(geminiConnectionHttpClientProvider);

    try {
      final http.Response response = await client
          .post(
            generateUri,
            headers: <String, String>{
              'content-type': 'application/json; charset=utf-8',
              'x-goog-api-key': trimmedKey,
            },
            body: jsonEncode(<String, Object?>{
              'contents': <Object?>[
                <String, Object?>{
                  'parts': <Object?>[
                    <String, Object?>{'text': 'OK'},
                  ],
                },
              ],
              'generationConfig': <String, Object?>{
                'maxOutputTokens': 4,
                'thinkingConfig': <String, Object?>{
                  'thinkingLevel': GeminiStoryAnalyzer.defaultThinkingLevel,
                },
              },
            }),
          )
          .timeout(const Duration(seconds: 15));

      final int status = response.statusCode;
      if (status < 200 || status >= 300) {
        return _mapConnectionErrorResponse(
          status: status,
          responseBody: utf8.decode(response.bodyBytes, allowMalformed: true),
          apiKey: trimmedKey,
          contextLabel: 'Analisis AI',
        );
      }

      final bool checkTtsModel = state.valueOrNull?.useGeminiTts ?? false;
      if (checkTtsModel) {
        final Uri ttsUri = Uri.https(
          GeminiTtsService.apiHost,
          '/v1beta/models/${GeminiTtsService.defaultModel}',
        );
        final http.Response ttsResponse = await client
            .get(
              ttsUri,
              headers: <String, String>{'x-goog-api-key': trimmedKey},
            )
            .timeout(const Duration(seconds: 10));
        final int ttsStatus = ttsResponse.statusCode;
        if (ttsStatus < 200 || ttsStatus >= 300) {
          return _mapConnectionErrorResponse(
            status: ttsStatus,
            responseBody: utf8.decode(
              ttsResponse.bodyBytes,
              allowMalformed: true,
            ),
            apiKey: trimmedKey,
            contextLabel: 'Suara Gemini TTS',
          );
        }
      }

      return const GeminiConnectionResult(
        status: GeminiConnectionStatus.ok,
        message: 'Koneksi Gemini berhasil! API key valid dan siap digunakan.',
      );
    } on TimeoutException {
      return const GeminiConnectionResult(
        status: GeminiConnectionStatus.networkError,
        message:
            'Koneksi ke Gemini melebihi batas waktu (timeout). Periksa koneksi internet perangkat Anda.',
      );
    } on SocketException {
      return const GeminiConnectionResult(
        status: GeminiConnectionStatus.networkError,
        message:
            'Tidak ada koneksi internet atau perangkat sedang offline. NARRA akan tetap memakai mode offline.',
      );
    } on http.ClientException {
      return const GeminiConnectionResult(
        status: GeminiConnectionStatus.networkError,
        message:
            'Gangguan jaringan saat menghubungi Gemini. Periksa koneksi internet perangkat Anda.',
      );
    } catch (_) {
      return const GeminiConnectionResult(
        status: GeminiConnectionStatus.serverError,
        message:
            'Gagal menguji koneksi Gemini. Periksa jaringan dan API key Anda.',
      );
    }
  }

  GeminiConnectionResult _mapConnectionErrorResponse({
    required int status,
    required String responseBody,
    required String apiKey,
    required String contextLabel,
  }) {
    final String detail =
        GeminiStoryAnalyzer.extractSanitizedGoogleErrorMessage(
          responseBody,
          apiKey: apiKey,
        );
    final String suffix = detail.isNotEmpty ? ' Detail: $detail' : '';

    if (status == 400 || status == 401 || status == 403) {
      return GeminiConnectionResult(
        status: GeminiConnectionStatus.invalidKey,
        message:
            'API key atau permintaan $contextLabel ditolak (HTTP $status).$suffix',
      );
    }
    if (status == 429) {
      return GeminiConnectionResult(
        status: GeminiConnectionStatus.quotaExceeded,
        message:
            'Kuota atau batas kecepatan Gemini sedang tercapai (HTTP 429).$suffix',
      );
    }
    return GeminiConnectionResult(
      status: GeminiConnectionStatus.serverError,
      message:
          'Server Gemini ($contextLabel) mengembalikan respons tak terduga (HTTP $status).$suffix',
    );
  }

  /// Deletes all cached `narration_metadata` entries via [NarrationMetadataDao]
  /// plus persisted offline Gemini TTS audio files in [FileVaultService] and
  /// legacy temp cache, returning the total removed item count.
  Future<int> clearAnalysisCache() async {
    final SettingsRepository repo = ref.read(settingsRepositoryProvider);
    final int deletedCount = await repo.clearAnalysisCache();
    int audioCleared = 0;
    try {
      final int vaultFreedBytes = await ref
          .read(fileVaultServiceProvider)
          .clearAllGeminiAudio();
      if (vaultFreedBytes > 0) {
        audioCleared += 1;
      }
    } catch (_) {}
    try {
      audioCleared += await ref.read(geminiTtsServiceProvider).clearAudioCache();
    } catch (_) {}
    ref.invalidate(geminiAudioCacheBytesProvider);
    ref.read(analysisCacheRevisionProvider.notifier).state++;
    return deletedCount + audioCleared;
  }

  Future<void> _mutateSettings(
    UserSettings Function(UserSettings current) transform,
  ) async {
    UserSettings current;
    final UserSettings? existing = state.valueOrNull;
    if (existing != null) {
      current = existing;
    } else {
      try {
        current = await future;
      } catch (_) {
        current = UserSettings.defaults();
      }
    }

    final UserSettings next = transform(
      current,
    ).copyWith(updatedAt: DateTime.now().toUtc());

    state = AsyncData<UserSettings>(next);

    // Serialize SQLite writes so rapid slider drags never write out of order.
    final SettingsRepository repo = ref.read(settingsRepositoryProvider);
    final Completer<void> done = Completer<void>();
    _writeChain = _writeChain
        .catchError((_) {})
        .then((_) async {
          try {
            await repo.saveSettings(next);
            done.complete();
          } catch (e, st) {
            done.completeError(e, st);
          }
        });
    return done.future;
  }
}
