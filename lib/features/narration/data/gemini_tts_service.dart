import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:narra/core/services/secure_storage_service.dart';
import 'package:narra/features/narration/data/gemini_story_analyzer.dart';
import 'package:narra/features/narration/data/wav_encoder.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Optional Gemini Natural TTS synthesizer (BYOK) with permanent per-book
/// offline vault storage, deduplicated prefetching, and a 429 cooldown circuit
/// breaker.
///
/// Calls `generativelanguage.googleapis.com` v1beta `generateContent` with
/// `responseModalities: ["AUDIO"]` and `speechConfig`, wraps raw PCM responses
/// via [WavEncoder.ensureWavBytes], and stores WAV clips permanently per book
/// under `<appSupportDir>/gemini_audio/<bookId>/<deterministicHash>.wav` via
/// [FileVaultService] (falling back to `<tempDir>/narra_gemini_tts_cache/` when
/// no `bookId` or [FileVaultService] is supplied).
///
/// The API key is read at call time from [SecureStorageService], passed only in
/// the `x-goog-api-key` header, and never logged, persisted to SQLite, or
/// included in exception messages.
class GeminiTtsService {
  GeminiTtsService({
    required SecureStorageService secureStorage,
    FileVaultService? fileVaultService,
    http.Client? client,
    this.model = defaultModel,
    this.requestTimeout = defaultRequestTimeout,
    this.maxCacheFiles = defaultMaxCacheFiles,
    this.rateLimitCooldown = const Duration(
      seconds: AppLimits.geminiTtsCooldownSeconds,
    ),
    DateTime Function()? clock,
    Future<Directory> Function()? tempDirectoryProvider,
  }) : _secureStorage = secureStorage,
       _fileVaultService = fileVaultService,
       _client = client ?? http.Client(),
       _ownsClient = client == null,
       _clock = clock ?? (() => DateTime.now().toUtc()),
       _tempDirectoryProvider = tempDirectoryProvider ?? getTemporaryDirectory;

  /// Configurable Gemini TTS model id.
  static const String defaultModel = 'gemini-3.8-flash-lite-tts';
  static const String apiHost = 'generativelanguage.googleapis.com';
  static const Duration defaultRequestTimeout = Duration(seconds: 45);
  static const int defaultMaxCacheFiles = 40;
  static const String cacheSubdirectoryName = 'narra_gemini_tts_cache';

  final SecureStorageService _secureStorage;
  final FileVaultService? _fileVaultService;
  final http.Client _client;
  final bool _ownsClient;
  final DateTime Function() _clock;
  final Future<Directory> Function() _tempDirectoryProvider;

  final String model;
  final Duration requestTimeout;
  final int maxCacheFiles;
  final Duration rateLimitCooldown;

  DateTime? _cooldownUntil;

  /// Deduplicates concurrent requests for identical `(bookId, model, voice,
  /// mood, intensity, text)` clips — e.g. when prefetch overlaps with playback.
  final Map<String, Future<File>> _inFlight = <String, Future<File>>{};

  /// Whether the 429 rate-limit cooldown circuit breaker is currently active.
  bool get isInCooldown {
    final DateTime? until = _cooldownUntil;
    if (until == null) return false;
    return _clock().isBefore(until);
  }

  /// Remaining cooldown duration (or [Duration.zero] if not cooling down).
  Duration get remainingCooldown {
    final DateTime? until = _cooldownUntil;
    if (until == null) return Duration.zero;
    final Duration diff = until.difference(_clock());
    return diff.isNegative ? Duration.zero : diff;
  }

  /// Clears any active cooldown (mainly useful in tests or after key update).
  void resetCooldown() {
    _cooldownUntil = null;
  }

  /// Closes the internally owned HTTP client, if one was created by this
  /// service. Injected clients remain owned by their caller.
  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }

  /// Whether a non-empty Gemini API key is configured. Never throws.
  Future<bool> hasApiKey() async {
    try {
      return await _secureStorage.hasGeminiApiKey();
    } catch (_) {
      return false;
    }
  }

  /// Checks whether a valid WAV clip for the exact parameters already exists on
  /// device storage. Makes **ZERO** network calls and **ZERO** API-key reads.
  Future<File?> findCachedAudio({
    String? bookId,
    required String text,
    String voiceName = AppLimits.defaultGeminiVoiceName,
    NarrationMood? mood,
    double? intensity,
  }) async {
    final String cleanText = text.trim();
    if (cleanText.isEmpty) return null;

    final String normalizedVoice = AppLimits.normalizeGeminiVoiceName(
      voiceName,
    );
    final NarrationMood effectiveMood = mood ?? NarrationMood.unknown;
    final String cacheKey = computeCacheKey(
      model: model,
      voiceName: normalizedVoice,
      mood: effectiveMood,
      text: cleanText,
    );

    try {
      final Directory dir = await _resolveStorageDirectory(
        bookId: bookId,
        create: false,
      );
      if (!await dir.exists()) return null;
      final File cachedFile = File(p.join(dir.path, '$cacheKey.wav'));
      if (!await cachedFile.exists()) return null;
      final int length = await cachedFile.length();
      if (length <= WavEncoder.wavHeaderBytes) return null;
      return cachedFile;
    } catch (_) {
      return null;
    }
  }

  /// Synthesizes [text] into a locally cached WAV [File] ready for playback.
  ///
  /// Always checks local disk cache first (even during a 429 cooldown).
  /// Throws [AiAnalysisException] (without leaking credentials) when uncached
  /// and in cooldown, when the API key is missing, offline, timed out, HTTP
  /// 4xx/429/5xx, or missing audio data.
  Future<File> synthesize({
    String? bookId,
    required String text,
    String voiceName = AppLimits.defaultGeminiVoiceName,
    NarrationMood? mood,
    double? intensity,
  }) async {
    final String cleanText = text.trim();
    if (cleanText.isEmpty) {
      throw const AiAnalysisException('Cannot synthesize empty text.');
    }

    final String normalizedVoice = AppLimits.normalizeGeminiVoiceName(
      voiceName,
    );
    final NarrationMood effectiveMood = mood ?? NarrationMood.unknown;
    final double clampedIntensity = AppLimits.clampUnitScore(intensity ?? 0.5);
    final String cacheKey = computeCacheKey(
      model: model,
      voiceName: normalizedVoice,
      mood: effectiveMood,
      text: cleanText,
    );
    final String flightKey = '${bookId ?? ''}|$cacheKey';

    final Future<File>? existingFlight = _inFlight[flightKey];
    if (existingFlight != null) {
      return existingFlight;
    }

    final Future<File> job = _synthesizeOrLoadCached(
      bookId: bookId,
      cacheKey: cacheKey,
      text: cleanText,
      voiceName: normalizedVoice,
      mood: effectiveMood,
      intensity: clampedIntensity,
    );
    _inFlight[flightKey] = job;
    return job.whenComplete(() {
      if (identical(_inFlight[flightKey], job)) {
        _inFlight.remove(flightKey);
      }
    });
  }

  /// Best-effort deduplicated background prefetch for an upcoming batch or
  /// segment. Skips silently when already cached, during a 429 cooldown, or
  /// when no API key is configured. Never throws.
  Future<void> prefetch({
    String? bookId,
    required String text,
    String voiceName = AppLimits.defaultGeminiVoiceName,
    NarrationMood? mood,
    double? intensity,
  }) async {
    final String clean = text.trim();
    if (clean.isEmpty) return;
    if (isInCooldown) return;
    final File? existing = await findCachedAudio(
      bookId: bookId,
      text: clean,
      voiceName: voiceName,
      mood: mood,
      intensity: intensity,
    );
    if (existing != null) return;
    if (!await hasApiKey()) return;
    try {
      await synthesize(
        bookId: bookId,
        text: clean,
        voiceName: voiceName,
        mood: mood,
        intensity: intensity,
      );
    } catch (_) {
      // Prefetch must never interrupt or surface errors during playback.
    }
  }

  /// Deletes all cached Gemini TTS `.wav` clips from both the permanent
  /// per-book vault (`<appSupportDir>/gemini_audio/`) and legacy temp cache,
  /// returning the number of deleted temp files (plus 1 when vault audio was
  /// freed). Safe and non-throwing.
  Future<int> clearAudioCache() async {
    int deletedCount = 0;

    if (_fileVaultService != null) {
      try {
        final int freedBytes = await _fileVaultService.clearAllGeminiAudio();
        if (freedBytes > 0) {
          deletedCount += 1;
        }
      } catch (_) {}
    }

    try {
      final Directory tempCacheDir = await _resolveLegacyTempCacheDirectory(
        create: false,
      );
      if (await tempCacheDir.exists()) {
        await for (final FileSystemEntity entity in tempCacheDir.list()) {
          if (entity is File && entity.path.toLowerCase().endsWith('.wav')) {
            try {
              await entity.delete();
              deletedCount++;
            } catch (_) {}
          }
        }
      }
    } catch (_) {}

    return deletedCount;
  }

  /// Builds a concise English audiobook narrator style description for
  /// Gemini 3.8 TTS `speechMetadata.style` using [mood] and [intensity].
  static String buildSpeechStyle({
    NarrationMood mood = NarrationMood.unknown,
    double intensity = 0.5,
  }) {
    final double clamped = AppLimits.clampUnitScore(intensity);
    final String intensityTone = clamped >= 0.72
        ? 'vivid, expressive'
        : (clamped <= 0.32 ? 'subtle, understated' : 'natural, balanced');

    final String moodStyle = switch (mood) {
      NarrationMood.calm =>
        'calm, warm, soothing rhythm with gentle breath pauses',
      NarrationMood.dialogue =>
        'lively conversational cadence with clear dialogue distinction',
      NarrationMood.romantic =>
        'warm, tender, intimate tone with soft lingering pauses',
      NarrationMood.tense =>
        'hushed, suspenseful, deliberate pacing with dramatic anticipation',
      NarrationMood.action =>
        'energetic, crisp, forward-moving urgency with clear articulation',
      NarrationMood.emotional =>
        'heartfelt, compassionate, expressive tone with thoughtful pauses',
      NarrationMood.unknown =>
        'warm, engaging audiobook narrator with smooth natural phrasing',
    };

    return 'Skilled human audiobook narrator, $intensityTone delivery, $moodStyle.';
  }

  /// Deterministic hex hash key for disk caching (zero external hash deps).
  ///
  /// Intentionally excludes volatile numeric intensity so prefetched batches
  /// and offline replays match saved WAV clips even across rule-based / AI
  /// intensity refinements for the same `(model, voice, mood, text)`.
  static String computeCacheKey({
    required String model,
    required String voiceName,
    required NarrationMood mood,
    required String text,
  }) {
    final String material =
        '$model|$voiceName|${mood.storageValue}|${text.trim()}';
    final List<int> bytes = utf8.encode(material);

    // Two independent 64-bit FNV-1a passes (forward + reversed with distinct
    // offsets) yield a deterministic 128-bit hex filename safe on all OSes.
    final BigInt mask64 = (BigInt.one << 64) - BigInt.one;
    final BigInt fnvPrime = BigInt.parse('1099511628211');

    BigInt h1 = BigInt.parse('14695981039346656037');
    for (final int b in bytes) {
      h1 = ((h1 ^ BigInt.from(b)) * fnvPrime) & mask64;
    }

    BigInt h2 = BigInt.parse('10995116282110000003');
    for (int i = bytes.length - 1; i >= 0; i--) {
      h2 = ((h2 ^ BigInt.from(bytes[i] ^ (i & 0xFF))) * fnvPrime) & mask64;
    }

    return '${h1.toRadixString(16).padLeft(16, '0')}'
        '${h2.toRadixString(16).padLeft(16, '0')}';
  }

  /// Builds the Gemini TTS `generateContent` JSON request body using verbatim
  /// story text and `speechMetadata.style`.
  Map<String, Object?> buildRequestBody({
    required String text,
    required String voiceName,
    required NarrationMood mood,
    required double intensity,
  }) {
    return <String, Object?>{
      'contents': <Object?>[
        <String, Object?>{
          'role': 'user',
          'parts': <Object?>[
            <String, Object?>{
              'text': text.trim(),
              'speechMetadata': <String, Object?>{
                'style': buildSpeechStyle(mood: mood, intensity: intensity),
              },
            },
          ],
        },
      ],
      'generationConfig': <String, Object?>{
        'responseModalities': <String>['AUDIO'],
        'speechConfig': <String, Object?>{
          'voiceConfig': <String, Object?>{
            'prebuiltVoiceConfig': <String, Object?>{'voiceName': voiceName},
          },
        },
      },
    };
  }

  Future<File> _synthesizeOrLoadCached({
    required String? bookId,
    required String cacheKey,
    required String text,
    required String voiceName,
    required NarrationMood mood,
    required double intensity,
  }) async {
    final bool usePersistentBookVault =
        bookId != null && bookId.trim().isNotEmpty && _fileVaultService != null;
    final Directory storageDir = await _resolveStorageDirectory(
      bookId: bookId,
      create: true,
    );
    final File cachedFile = File(p.join(storageDir.path, '$cacheKey.wav'));

    if (await cachedFile.exists()) {
      try {
        final int length = await cachedFile.length();
        if (length > WavEncoder.wavHeaderBytes) {
          if (!usePersistentBookVault) {
            try {
              await cachedFile.setLastModified(DateTime.now());
            } catch (_) {}
          }
          return cachedFile;
        }
      } catch (_) {
        // Fall through to re-synthesize if cached file is unreadable.
      }
    }

    if (isInCooldown) {
      throw const AiAnalysisException(
        'Gemini TTS cooldown active after HTTP 429.',
        isQuotaOrRateLimit: true,
      );
    }

    final String apiKey = await _readApiKeyOrThrow();
    final Uint8List wavBytes = await _requestAudioBytes(
      apiKey: apiKey,
      text: text,
      voiceName: voiceName,
      mood: mood,
      intensity: intensity,
    );

    await _writeAtomically(cachedFile, wavBytes);
    if (!usePersistentBookVault) {
      await _pruneLruCache(storageDir, keepPath: cachedFile.path);
    }
    return cachedFile;
  }

  Future<String> _readApiKeyOrThrow() async {
    String? apiKey;
    try {
      apiKey = await _secureStorage.getGeminiApiKey();
    } catch (e, st) {
      throw AiAnalysisException(
        'Unable to read the Gemini API key.',
        cause: e,
        stackTrace: st,
      );
    }
    if (apiKey == null || apiKey.isEmpty) {
      throw const AiAnalysisException('Gemini API key is not configured.');
    }
    return apiKey;
  }

  Future<Uint8List> _requestAudioBytes({
    required String apiKey,
    required String text,
    required String voiceName,
    required NarrationMood mood,
    required double intensity,
  }) async {
    final Uri uri = Uri.https(apiHost, '/v1beta/models/$model:generateContent');
    final Map<String, Object?> body = buildRequestBody(
      text: text,
      voiceName: voiceName,
      mood: mood,
      intensity: intensity,
    );

    final http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: <String, String>{
              'content-type': 'application/json; charset=utf-8',
              'x-goog-api-key': apiKey,
            },
            body: jsonEncode(body),
          )
          .timeout(requestTimeout);
    } on TimeoutException catch (e, st) {
      throw AiAnalysisException(
        'Gemini TTS request timed out.',
        isTimeout: true,
        cause: e,
        stackTrace: st,
      );
    } on SocketException catch (e, st) {
      throw AiAnalysisException(
        'No internet connection to reach Gemini TTS.',
        isNetworkError: true,
        cause: e,
        stackTrace: st,
      );
    } on http.ClientException catch (e, st) {
      throw AiAnalysisException(
        'Network error while contacting Gemini TTS.',
        isNetworkError: true,
        cause: e,
        stackTrace: st,
      );
    } catch (e, st) {
      throw AiAnalysisException(
        'Unexpected error while contacting Gemini TTS.',
        cause: e,
        stackTrace: st,
      );
    }

    final int status = response.statusCode;
    final String decodedBody = utf8.decode(
      response.bodyBytes,
      allowMalformed: true,
    );
    if (status == 429) {
      _cooldownUntil = _clock().add(rateLimitCooldown);
      final String detail =
          GeminiStoryAnalyzer.extractSanitizedGoogleErrorMessage(
            decodedBody,
            apiKey: apiKey,
          );
      throw AiAnalysisException(
        detail.isNotEmpty
            ? 'Gemini TTS quota or rate limit reached (HTTP 429): $detail'
            : 'Gemini TTS quota or rate limit reached (HTTP 429).',
        isQuotaOrRateLimit: true,
        httpStatusCode: 429,
      );
    }
    if (status < 200 || status >= 300) {
      final String detail =
          GeminiStoryAnalyzer.extractSanitizedGoogleErrorMessage(
            decodedBody,
            apiKey: apiKey,
          );
      final String baseMessage = status >= 500
          ? 'Gemini TTS service error (HTTP $status).'
          : 'Gemini TTS rejected the request (HTTP $status).';
      throw AiAnalysisException(
        detail.isNotEmpty ? '$baseMessage $detail' : baseMessage,
        httpStatusCode: status,
      );
    }

    return extractAudioBytes(decodedBody);
  }

  /// Extracts base64 `inlineData` audio from a `generateContent` response and
  /// ensures it is wrapped in a playable WAV container.
  static Uint8List extractAudioBytes(String responseBody) {
    try {
      final Object? envelope = jsonDecode(responseBody);
      if (envelope is! Map) {
        throw const FormatException('Response is not a JSON object.');
      }
      final Object? feedback = envelope['promptFeedback'];
      if (feedback is Map && feedback['blockReason'] != null) {
        throw const AiAnalysisException('Gemini TTS blocked the request.');
      }
      final Object? candidates = envelope['candidates'];
      if (candidates is! List || candidates.isEmpty) {
        throw const FormatException('No candidates in Gemini TTS response.');
      }
      final Object? first = candidates.first;
      if (first is! Map) {
        throw const FormatException('Invalid candidate entry.');
      }
      final Object? content = first['content'];
      final Object? parts = content is Map ? content['parts'] : null;
      if (parts is! List || parts.isEmpty) {
        throw const FormatException('No content parts in Gemini TTS response.');
      }

      for (final Object? part in parts) {
        if (part is! Map) continue;
        final Object? inline = part['inlineData'] ?? part['inline_data'];
        if (inline is! Map) continue;
        final Object? rawData = inline['data'];
        if (rawData is! String || rawData.trim().isEmpty) continue;
        final Object? rawMime = inline['mimeType'] ?? inline['mime_type'];
        final String? mimeType = rawMime is String ? rawMime : null;

        final Uint8List decoded = base64Decode(rawData.trim());
        if (decoded.isEmpty) {
          throw const FormatException('Decoded Gemini audio payload is empty.');
        }
        return WavEncoder.ensureWavBytes(decoded, mimeType: mimeType);
      }

      throw const FormatException(
        'Gemini TTS response did not contain inlineData audio.',
      );
    } on AiAnalysisException {
      rethrow;
    } catch (e, st) {
      throw AiAnalysisException(
        'Gemini TTS returned an invalid or missing audio payload.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<Directory> _resolveStorageDirectory({
    required String? bookId,
    required bool create,
  }) async {
    if (bookId != null && bookId.trim().isNotEmpty && _fileVaultService != null) {
      if (create) {
        return _fileVaultService.getGeminiAudioDir(bookId);
      }
      final Directory root = await _fileVaultService.getVaultRoot();
      final String sanitized = bookId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      return Directory(
        p.join(root.path, FileVaultService.geminiAudioDirectoryName, sanitized),
      );
    }
    return _resolveLegacyTempCacheDirectory(create: create);
  }

  Future<Directory> _resolveLegacyTempCacheDirectory({
    required bool create,
  }) async {
    final Directory tempRoot = await _tempDirectoryProvider();
    final Directory cacheDir = Directory(
      p.join(tempRoot.path, cacheSubdirectoryName),
    );
    if (create && !await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    return cacheDir;
  }

  Future<void> _writeAtomically(File target, Uint8List bytes) async {
    final File tmp = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      try {
        await tmp.rename(target.path);
      } catch (_) {
        await target.writeAsBytes(bytes, flush: true);
        if (await tmp.exists()) {
          try {
            await tmp.delete();
          } catch (_) {}
        }
      }
    } catch (e, st) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      throw AiAnalysisException(
        'Failed to cache synthesized Gemini audio on device.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<void> _pruneLruCache(
    Directory cacheDir, {
    required String keepPath,
  }) async {
    if (maxCacheFiles <= 0) return;
    try {
      final List<({File file, DateTime modified})> entries =
          <({File file, DateTime modified})>[];
      await for (final FileSystemEntity entity in cacheDir.list()) {
        if (entity is File && entity.path.toLowerCase().endsWith('.wav')) {
          try {
            final FileStat stat = await entity.stat();
            entries.add((file: entity, modified: stat.modified));
          } catch (_) {}
        }
      }
      if (entries.length <= maxCacheFiles) return;

      entries.sort((a, b) => a.modified.compareTo(b.modified));
      int remaining = entries.length;
      for (final entry in entries) {
        if (remaining <= maxCacheFiles) break;
        if (entry.file.path == keepPath) continue;
        try {
          await entry.file.delete();
          remaining--;
        } catch (_) {}
      }
    } catch (_) {
      // Cache pruning is best-effort only.
    }
  }
}
