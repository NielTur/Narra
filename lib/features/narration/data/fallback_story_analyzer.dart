import 'dart:async';
import 'dart:math' as math;

import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/database/daos/narration_metadata_dao.dart';
import 'package:narra/features/narration/data/gemini_story_analyzer.dart';
import 'package:narra/features/narration/domain/narration_metadata.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/narration/domain/story_context_analyzer.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/features/settings/domain/user_settings.dart';

/// Composite [StoryContextAnalyzer] pairing optional Gemini AI analysis with
/// the offline [RuleBasedStoryAnalyzer] fallback (PRD Sections 6.5, 6.6 & 12.5).
///
/// Gemini is invoked **only** when:
/// 1. `aiAnalysisEnabled` is `true`,
/// 2. `aiConsentAccepted` is `true`, and
/// 3. a non-empty user API key is stored in secure storage.
///
/// Otherwise, or on any Gemini error (offline, timeout, HTTP 4xx/5xx/429,
/// malformed JSON), analysis falls back immediately to [ruleBasedAnalyzer] so
/// TTS playback never stalls. Cached `manual` overrides are never overwritten,
/// up-to-date cached `ai` rows are reused without network calls, and adjacent
/// segments always undergo [AppLimits.smoothRateTransition].
class FallbackStoryAnalyzer implements StoryContextAnalyzer {
  FallbackStoryAnalyzer({
    required StoryContextAnalyzer ruleBasedAnalyzer,
    required GeminiStoryAnalyzer geminiAnalyzer,
    required Future<UserSettings> Function() loadSettings,
    NarrationMetadataDao? metadataDao,
    bool autoPrefetchNextWindow = false,
    int? prefetchWindowSize,
    void Function(String? notice)? onAiStatusChanged,
  }) : _ruleBasedAnalyzer = ruleBasedAnalyzer,
       _geminiAnalyzer = geminiAnalyzer,
       _loadSettings = loadSettings,
       _metadataDao = metadataDao,
       _autoPrefetchNextWindow = autoPrefetchNextWindow,
       _prefetchWindowSize =
           (prefetchWindowSize ?? GeminiStoryAnalyzer.defaultBatchSize).clamp(
             1,
             GeminiStoryAnalyzer.maxBatchSize,
           ),
       _onAiStatusChanged = onAiStatusChanged;

  final StoryContextAnalyzer _ruleBasedAnalyzer;
  final GeminiStoryAnalyzer _geminiAnalyzer;
  final Future<UserSettings> Function() _loadSettings;
  final NarrationMetadataDao? _metadataDao;
  final bool _autoPrefetchNextWindow;
  final int _prefetchWindowSize;
  void Function(String? notice)? _onAiStatusChanged;

  /// Registers or updates the AI status/fallback notice listener.
  void setOnAiStatusChanged(void Function(String? notice)? callback) {
    _onAiStatusChanged = callback;
  }

  /// Deduplicates concurrent requests targeting the exact same book window
  /// (e.g. background prefetch overlapping with playback advancing).
  final Map<String, Future<List<NarrationMetadata>>> _inFlightWindows =
      <String, Future<List<NarrationMetadata>>>{};

  @override
  String get analysisVersion => _geminiAnalyzer.analysisVersion;

  @override
  Future<List<NarrationMetadata>> analyzeWindow({
    required List<TextSegment> segments,
    required int startIndex,
    required int count,
  }) {
    if (segments.isEmpty || count <= 0 || startIndex >= segments.length) {
      return Future<List<NarrationMetadata>>.value(const <NarrationMetadata>[]);
    }
    final int safeStart = startIndex.clamp(0, segments.length - 1);
    final int safeEnd = math.min(segments.length, safeStart + count);
    if (safeEnd <= safeStart) {
      return Future<List<NarrationMetadata>>.value(const <NarrationMetadata>[]);
    }

    return _analyzeWindowInternal(
      segments: segments,
      safeStart: safeStart,
      safeEnd: safeEnd,
      isPrefetch: false,
    );
  }

  /// Best-effort background prefetch for upcoming segments so playback stays
  /// off the network hot path. Never throws and never chains additional
  /// prefetches.
  Future<void> prefetchWindow({
    required List<TextSegment> segments,
    required int startIndex,
    int? count,
  }) async {
    if (segments.isEmpty || startIndex >= segments.length) return;
    final int safeStart = startIndex.clamp(0, segments.length - 1);
    final int effectiveCount = (count ?? _prefetchWindowSize).clamp(
      1,
      GeminiStoryAnalyzer.maxBatchSize,
    );
    final int safeEnd = math.min(segments.length, safeStart + effectiveCount);
    if (safeEnd <= safeStart) return;

    try {
      await _analyzeWindowInternal(
        segments: segments,
        safeStart: safeStart,
        safeEnd: safeEnd,
        isPrefetch: true,
      );
    } catch (_) {
      // Prefetch is strictly best-effort.
    }
  }

  Future<List<NarrationMetadata>> _analyzeWindowInternal({
    required List<TextSegment> segments,
    required int safeStart,
    required int safeEnd,
    required bool isPrefetch,
  }) {
    final String windowKey =
        '${segments[safeStart].bookId}:$safeStart:$safeEnd';
    final Future<List<NarrationMetadata>>? existing =
        _inFlightWindows[windowKey];
    if (existing != null) {
      return existing;
    }

    final Future<List<NarrationMetadata>> future = _runWindow(
      segments: segments,
      safeStart: safeStart,
      safeEnd: safeEnd,
      isPrefetch: isPrefetch,
    );
    _inFlightWindows[windowKey] = future;
    return future.whenComplete(() {
      if (identical(_inFlightWindows[windowKey], future)) {
        _inFlightWindows.remove(windowKey);
      }
    });
  }

  Future<List<NarrationMetadata>> _runWindow({
    required List<TextSegment> segments,
    required int safeStart,
    required int safeEnd,
    required bool isPrefetch,
  }) async {
    final bool aiEligible = await _isAiEligible();
    if (!aiEligible) {
      if (isPrefetch) return const <NarrationMetadata>[];
      _onAiStatusChanged?.call(null);
      return _safeRuleBased(
        segments: segments,
        startIndex: safeStart,
        count: safeEnd - safeStart,
      );
    }

    // Load cached rows for the window plus the preceding segment so adjacent
    // rate smoothing remains continuous across window boundaries.
    final List<String> lookupIds = <String>[
      if (safeStart > 0) segments[safeStart - 1].id,
      for (int i = safeStart; i < safeEnd; i++) segments[i].id,
    ];

    Map<String, NarrationMetadata> cachedBySegmentId =
        const <String, NarrationMetadata>{};
    if (_metadataDao != null) {
      try {
        cachedBySegmentId = await _metadataDao.getBySegmentIds(lookupIds);
      } catch (_) {
        cachedBySegmentId = const <String, NarrationMetadata>{};
      }
    }

    final List<int> indicesNeedingAi = <int>[];
    for (int i = safeStart; i < safeEnd; i++) {
      final NarrationMetadata? cached = cachedBySegmentId[segments[i].id];
      if (cached == null || !_shouldPreserveCached(cached)) {
        indicesNeedingAi.add(i);
      }
    }

    // Every segment in this window is already manual or up-to-date AI:
    // reuse cache directly without touching the network.
    if (indicesNeedingAi.isEmpty) {
      _onAiStatusChanged?.call(null);
      final List<NarrationMetadata> cachedResults = <NarrationMetadata>[
        for (int i = safeStart; i < safeEnd; i++)
          _clampMetadata(cachedBySegmentId[segments[i].id]!),
      ];
      if (!isPrefetch && _autoPrefetchNextWindow && safeEnd < segments.length) {
        unawaited(
          prefetchWindow(
            segments: segments,
            startIndex: safeEnd,
            count: _prefetchWindowSize,
          ),
        );
      }
      return cachedResults;
    }

    Map<String, NarrationMetadata> aiBySegmentId =
        const <String, NarrationMetadata>{};
    Object? lastError;
    try {
      final Duration overallLimit =
          _geminiAnalyzer.requestTimeout + const Duration(seconds: 1);
      final List<NarrationMetadata> aiItems = await _geminiAnalyzer
          .analyzeIndices(segments: segments, indices: indicesNeedingAi)
          .timeout(overallLimit);
      aiBySegmentId = <String, NarrationMetadata>{
        for (final NarrationMetadata item in aiItems) item.segmentId: item,
      };
    } catch (error) {
      lastError = error;
      aiBySegmentId = const <String, NarrationMetadata>{};
    }

    // Complete failure (offline, timeout, 429/500, malformed JSON): fall back
    // cleanly to local rule-based pacing without scheduling more network work.
    if (aiBySegmentId.isEmpty) {
      if (isPrefetch) return const <NarrationMetadata>[];
      _onAiStatusChanged?.call(_formatAiFallbackNotice(lastError));
      return _safeRuleBased(
        segments: segments,
        startIndex: safeStart,
        count: safeEnd - safeStart,
      );
    }

    _onAiStatusChanged?.call(null);

    // For any segments omitted or rejected from a partial AI response, compute
    // offline rule-based fallbacks over only those missing runs.
    final List<int> missingIndices = <int>[
      for (final int i in indicesNeedingAi)
        if (!aiBySegmentId.containsKey(segments[i].id)) i,
    ];
    final Map<String, NarrationMetadata> fallbackBySegmentId =
        <String, NarrationMetadata>{};
    if (missingIndices.isNotEmpty) {
      int runStart = missingIndices.first;
      int runEnd = runStart;
      for (int k = 1; k <= missingIndices.length; k++) {
        final bool contiguous =
            k < missingIndices.length && missingIndices[k] == runEnd + 1;
        if (contiguous) {
          runEnd = missingIndices[k];
          continue;
        }
        final List<NarrationMetadata> fallbackRun = await _safeRuleBased(
          segments: segments,
          startIndex: runStart,
          count: runEnd - runStart + 1,
        );
        for (final NarrationMetadata item in fallbackRun) {
          fallbackBySegmentId[item.segmentId] = item;
        }
        if (k < missingIndices.length) {
          runStart = missingIndices[k];
          runEnd = runStart;
        }
      }
    }

    double? previousRate = safeStart > 0
        ? cachedBySegmentId[segments[safeStart - 1].id]?.rateMultiplier
        : null;
    if (previousRate != null) {
      previousRate = AppLimits.clampRateMultiplier(previousRate);
    }

    final List<NarrationMetadata> results = <NarrationMetadata>[];
    final List<NarrationMetadata> toPersist = <NarrationMetadata>[];

    for (int i = safeStart; i < safeEnd; i++) {
      final TextSegment segment = segments[i];
      final NarrationMetadata? cached = cachedBySegmentId[segment.id];

      // Never overwrite manual overrides; reuse current-version AI rows.
      if (cached != null && _shouldPreserveCached(cached)) {
        final NarrationMetadata preserved = _clampMetadata(cached);
        results.add(preserved);
        previousRate = preserved.rateMultiplier;
        continue;
      }

      final NarrationMetadata? aiItem = aiBySegmentId[segment.id];
      if (aiItem != null) {
        final NarrationMetadata smoothed = _smoothAndClamp(
          aiItem,
          previousRate: previousRate,
        );
        results.add(smoothed);
        toPersist.add(smoothed);
        previousRate = smoothed.rateMultiplier;
        continue;
      }

      final NarrationMetadata fallback =
          fallbackBySegmentId[segment.id] ??
          NarrationMetadataFallback.forSegment(segment);
      final NarrationMetadata smoothedFallback =
          fallback.source == NarrationSource.manual
          ? _clampMetadata(fallback)
          : _smoothAndClamp(fallback, previousRate: previousRate);
      results.add(smoothedFallback);
      if (smoothedFallback.source == NarrationSource.ruleBased) {
        toPersist.add(smoothedFallback);
      }
      previousRate = smoothedFallback.rateMultiplier;
    }

    if (toPersist.isNotEmpty && _metadataDao != null) {
      try {
        await _metadataDao.upsertMetadataBatch(toPersist);
      } catch (_) {
        // Cache persistence failure must never interrupt narration playback.
      }
    }

    if (!isPrefetch && _autoPrefetchNextWindow && safeEnd < segments.length) {
      unawaited(
        prefetchWindow(
          segments: segments,
          startIndex: safeEnd,
          count: _prefetchWindowSize,
        ),
      );
    }

    return results;
  }

  Future<bool> _isAiEligible() async {
    final UserSettings settings;
    try {
      settings = await _loadSettings();
    } catch (_) {
      return false;
    }
    if (!settings.aiAnalysisEnabled || !settings.aiConsentAccepted) {
      return false;
    }
    return _geminiAnalyzer.hasApiKey();
  }

  bool _shouldPreserveCached(NarrationMetadata existing) {
    if (existing.source == NarrationSource.manual) {
      return true;
    }
    return existing.source == NarrationSource.ai &&
        existing.analysisVersion == _geminiAnalyzer.analysisVersion;
  }

  NarrationMetadata _smoothAndClamp(
    NarrationMetadata item, {
    required double? previousRate,
  }) {
    final NarrationMetadata clamped = _clampMetadata(item);
    final double smoothedRate = previousRate != null
        ? AppLimits.clampRateMultiplier(
            AppLimits.smoothRateTransition(
              previousRate: previousRate,
              targetRate: clamped.rateMultiplier,
              maxDelta: AppLimits.maxAdjacentRateDelta,
            ),
          )
        : clamped.rateMultiplier;
    return clamped.copyWith(rateMultiplier: smoothedRate);
  }

  NarrationMetadata _clampMetadata(NarrationMetadata item) {
    return item.copyWith(
      intensity: AppLimits.clampUnitScore(item.intensity),
      rateMultiplier: AppLimits.clampRateMultiplier(item.rateMultiplier),
      pitchAdjustment: item.pitchAdjustment != null
          ? AppLimits.clampPitchAdjustment(item.pitchAdjustment!)
          : null,
      pauseAfterMs: AppLimits.clampPauseMs(item.pauseAfterMs),
      confidence: item.confidence != null
          ? AppLimits.clampUnitScore(item.confidence!)
          : null,
    );
  }

  static String _formatAiFallbackNotice(Object? error) {
    if (error is TimeoutException) {
      return 'Analisis AI melebihi batas waktu (timeout) · memakai Rule-based lokal.';
    }
    if (error is AiAnalysisException) {
      if (error.isQuotaOrRateLimit) {
        return 'Kuota Analisis AI tercapai (HTTP 429) · memakai Rule-based lokal.';
      }
      if (error.isTimeout) {
        return 'Analisis AI melebihi batas waktu (timeout) · memakai Rule-based lokal.';
      }
      if (error.isNetworkError) {
        return 'Tidak ada koneksi internet untuk Analisis AI · memakai Rule-based lokal.';
      }
      if (error.httpStatusCode != null) {
        return 'Analisis AI gagal (HTTP ${error.httpStatusCode}) · memakai Rule-based lokal.';
      }
    }
    return 'Analisis AI tidak tersedia · memakai Rule-based lokal.';
  }

  Future<List<NarrationMetadata>> _safeRuleBased({
    required List<TextSegment> segments,
    required int startIndex,
    required int count,
  }) async {
    try {
      return await _ruleBasedAnalyzer.analyzeWindow(
        segments: segments,
        startIndex: startIndex,
        count: count,
      );
    } catch (_) {
      final int safeStart = startIndex.clamp(0, segments.length - 1);
      final int safeEnd = math.min(segments.length, safeStart + count);
      return <NarrationMetadata>[
        for (int i = safeStart; i < safeEnd; i++)
          NarrationMetadataFallback.forSegment(segments[i]),
      ];
    }
  }
}
