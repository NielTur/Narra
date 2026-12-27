import 'dart:math' as math;

import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/constants/pacing_defaults.dart';
import 'package:narra/database/daos/narration_metadata_dao.dart';
import 'package:narra/features/narration/domain/narration_metadata.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/narration/domain/story_context_analyzer.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:uuid/uuid.dart';

/// Offline rule-based Adaptive Pacing analyzer (PRD Sections 6.3, 6.4 & 6.6).
///
/// Inspects a sliding context window (`[i - 2 .. i + 2]`) rather than isolated
/// paragraphs, combining bilingual (ID/EN) lexicons, dialogue markers, sentence
/// cadence, and punctuation intensity. Applies adjacent rate smoothing and
/// persists computed results into [NarrationMetadataDao] while never
/// overwriting `manual` or `ai` metadata.
class RuleBasedStoryAnalyzer implements StoryContextAnalyzer {
  RuleBasedStoryAnalyzer({
    NarrationMetadataDao? metadataDao,
    Uuid? uuid,
    DateTime Function()? clock,
  }) : _metadataDao = metadataDao,
       _uuid = uuid ?? const Uuid(),
       _clock = clock ?? (() => DateTime.now().toUtc());

  final NarrationMetadataDao? _metadataDao;
  final Uuid _uuid;
  final DateTime Function() _clock;

  static final RegExp _wordRegex = RegExp(
    r'[a-zA-Z\u00C0-\u024F]+(?:-[a-zA-Z\u00C0-\u024F]+)*',
  );
  static final RegExp _quotedSpanRegex = RegExp(
    r'(?:"[^"]+"|“[^”]+”|«[^»]+»)',
  );
  static final RegExp _dialogueDashLineRegex = RegExp(
    r'(?:^|\n)\s*(?:—|–|-)\s+\S',
  );
  static final RegExp _sentenceSplitRegex = RegExp(r'[.!?…]+');
  static final RegExp _ellipsisRegex = RegExp(r'(?:\.{3,}|…)');

  static const double _centerWeight = 1.0;
  static const double _nearNeighborWeight = 0.40;
  static const double _farNeighborWeight = 0.16;

  /// Minimum blended score required to assign a concrete mood instead of
  /// [NarrationMood.unknown].
  static const double _minMoodScoreThreshold = 0.65;

  @override
  String get analysisVersion => PacingDefaults.ruleAnalysisVersion;

  @override
  Future<List<NarrationMetadata>> analyzeWindow({
    required List<TextSegment> segments,
    required int startIndex,
    required int count,
  }) async {
    if (segments.isEmpty || count <= 0 || startIndex >= segments.length) {
      return const <NarrationMetadata>[];
    }

    final int safeStart = startIndex.clamp(0, segments.length - 1);
    final int safeEnd = math.min(segments.length, safeStart + count);
    if (safeEnd <= safeStart) {
      return const <NarrationMetadata>[];
    }

    // Load cached metadata for the requested slice plus the preceding segment
    // so adjacent rate smoothing remains continuous across windows.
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

    // Precompute single-segment feature vectors across the full context span.
    final int contextStart = math.max(0, safeStart - 2);
    final int contextEnd = math.min(segments.length, safeEnd + 2);
    final Map<int, _SegmentFeatures> featuresByIndex = <int, _SegmentFeatures>{};
    for (int i = contextStart; i < contextEnd; i++) {
      try {
        featuresByIndex[i] = _extractFeatures(segments[i].content);
      } catch (_) {
        featuresByIndex[i] = _SegmentFeatures.empty;
      }
    }

    double? previousRate = safeStart > 0
        ? cachedBySegmentId[segments[safeStart - 1].id]?.rateMultiplier
        : null;

    final List<NarrationMetadata> results = <NarrationMetadata>[];
    final List<NarrationMetadata> toPersist = <NarrationMetadata>[];
    final DateTime now = _clock().toUtc();

    for (int i = safeStart; i < safeEnd; i++) {
      final TextSegment segment = segments[i];
      final NarrationMetadata? cached = cachedBySegmentId[segment.id];

      if (cached != null && _shouldPreserveCached(cached)) {
        final NarrationMetadata clampedCached = _clampMetadata(cached);
        results.add(clampedCached);
        previousRate = clampedCached.rateMultiplier;
        continue;
      }

      try {
        final NarrationMetadata computed = _classifyWithContext(
          segment: segment,
          index: i,
          totalSegments: segments.length,
          featuresByIndex: featuresByIndex,
          previousRate: previousRate,
          now: now,
        );
        results.add(computed);
        toPersist.add(computed);
        previousRate = computed.rateMultiplier;
      } catch (_) {
        final NarrationMetadata fallback = NarrationMetadataFallback.forSegment(
          segment,
          now: now,
        );
        results.add(fallback);
        previousRate = fallback.rateMultiplier;
      }
    }

    if (toPersist.isNotEmpty && _metadataDao != null) {
      try {
        await _metadataDao.upsertMetadataBatch(toPersist);
      } catch (_) {
        // Cache persistence failure must never interrupt narration playback.
      }
    }

    return results;
  }

  bool _shouldPreserveCached(NarrationMetadata existing) {
    // Never overwrite user manual overrides or higher-priority AI analyses.
    if (existing.source == NarrationSource.manual ||
        existing.source == NarrationSource.ai) {
      return true;
    }
    return existing.source == NarrationSource.ruleBased &&
        existing.analysisVersion == analysisVersion;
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

  NarrationMetadata _classifyWithContext({
    required TextSegment segment,
    required int index,
    required int totalSegments,
    required Map<int, _SegmentFeatures> featuresByIndex,
    required double? previousRate,
    required DateTime now,
  }) {
    final _SegmentFeatures center =
        featuresByIndex[index] ?? _SegmentFeatures.empty;

    final Map<NarrationMood, double> blendedScores = <NarrationMood, double>{
      NarrationMood.calm: 0.0,
      NarrationMood.dialogue: 0.0,
      NarrationMood.romantic: 0.0,
      NarrationMood.tense: 0.0,
      NarrationMood.action: 0.0,
      NarrationMood.emotional: 0.0,
    };

    double weightedPunctuationIntensity = 0.0;
    double totalWeight = 0.0;

    final int winStart = math.max(0, index - 2);
    final int winEnd = math.min(totalSegments - 1, index + 2);

    for (int j = winStart; j <= winEnd; j++) {
      final int distance = (j - index).abs();
      final double weight = switch (distance) {
        0 => _centerWeight,
        1 => _nearNeighborWeight,
        _ => _farNeighborWeight,
      };
      final _SegmentFeatures feat =
          featuresByIndex[j] ?? _SegmentFeatures.empty;

      totalWeight += weight;
      weightedPunctuationIntensity += feat.punctuationIntensity * weight;

      for (final MapEntry<NarrationMood, double> entry
          in feat.moodScores.entries) {
        // Dialogue is strongly local to the speaking paragraph, so dampen
        // dialogue bleed from distant neighbors slightly more than atmosphere.
        final double effectiveWeight =
            entry.key == NarrationMood.dialogue && distance > 0
            ? weight * 0.45
            : weight;
        blendedScores[entry.key] =
            (blendedScores[entry.key] ?? 0.0) + entry.value * effectiveWeight;
      }
    }

    NarrationMood bestMood = NarrationMood.unknown;
    double bestScore = 0.0;
    double secondBestScore = 0.0;

    for (final MapEntry<NarrationMood, double> entry in blendedScores.entries) {
      if (entry.value > bestScore) {
        secondBestScore = bestScore;
        bestScore = entry.value;
        bestMood = entry.key;
      } else if (entry.value > secondBestScore) {
        secondBestScore = entry.value;
      }
    }

    if (bestScore < _minMoodScoreThreshold) {
      bestMood = NarrationMood.unknown;
    }

    final MoodPacingProfile profile = PacingDefaults.profileFor(bestMood);

    final double avgPunct = totalWeight > 0
        ? weightedPunctuationIntensity / totalWeight
        : 0.0;
    final double scoreStrength = (bestScore / 4.5).clamp(0.0, 1.0);

    final double rawIntensity = bestMood == NarrationMood.unknown
        ? (profile.defaultIntensity + avgPunct * 0.2).clamp(0.15, 0.5)
        : (profile.defaultIntensity * 0.65 +
              scoreStrength * 0.25 +
              avgPunct * 0.15);
    final double intensity = AppLimits.clampUnitScore(rawIntensity);

    // Target rate multiplier nudged subtly by intensity, then clamped and
    // smoothed against the previous segment (max delta 0.06).
    final double intensityDelta = intensity - profile.defaultIntensity;
    final double rateNudge = switch (bestMood) {
      NarrationMood.action => intensityDelta * 0.08,
      NarrationMood.tense ||
      NarrationMood.emotional ||
      NarrationMood.romantic => -intensityDelta * 0.06,
      _ => 0.0,
    };

    final double targetMultiplier = AppLimits.clampRateMultiplier(
      profile.rateMultiplier + rateNudge,
    );

    final double smoothedMultiplier = previousRate != null
        ? AppLimits.clampRateMultiplier(
            AppLimits.smoothRateTransition(
              previousRate: previousRate,
              targetRate: targetMultiplier,
              maxDelta: AppLimits.maxAdjacentRateDelta,
            ),
          )
        : targetMultiplier;

    // Pause duration scaled safely from mood profile + trailing punctuation.
    int pauseMs = profile.pauseAfterMs;
    if (center.hasEllipsis) {
      pauseMs += 100;
    }
    if (bestMood == NarrationMood.action && center.exclamationCount > 0) {
      pauseMs -= 30;
    }
    pauseMs = AppLimits.clampPauseMs(pauseMs);

    final double pitchAdjustment = AppLimits.clampPitchAdjustment(
      profile.pitchAdjustment,
    );

    // Heuristic confidence stays honestly bounded below 0.90 (PRD 6.4 & 6.6).
    final double margin = bestScore > 0
        ? ((bestScore - secondBestScore) / bestScore).clamp(0.0, 1.0)
        : 0.0;
    final double confidence = bestMood == NarrationMood.unknown
        ? 0.25
        : AppLimits.clampUnitScore(
            0.35 + scoreStrength * 0.35 + margin * 0.18,
          ).clamp(0.25, 0.88).toDouble();

    return NarrationMetadata(
      id: _uuid.v4(),
      segmentId: segment.id,
      mood: bestMood,
      intensity: intensity,
      rateMultiplier: smoothedMultiplier,
      pitchAdjustment: pitchAdjustment,
      pauseAfterMs: pauseMs,
      source: NarrationSource.ruleBased,
      confidence: confidence,
      analysisVersion: analysisVersion,
      updatedAt: now,
    );
  }

  _SegmentFeatures _extractFeatures(String rawText) {
    final String text = rawText.trim();
    if (text.isEmpty) return _SegmentFeatures.empty;

    final String lower = text.toLowerCase();
    final List<String> words = _wordRegex
        .allMatches(lower)
        .map((RegExpMatch m) => m.group(0)!)
        .toList(growable: false);
    final int wordCount = words.length;

    final Map<String, int> wordCounts = <String, int>{};
    for (final String word in words) {
      wordCounts[word] = (wordCounts[word] ?? 0) + 1;
    }

    // Sentence cadence
    final List<String> sentences = text
        .split(_sentenceSplitRegex)
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty)
        .toList(growable: false);
    final int sentenceCount = math.max(1, sentences.length);
    final double avgSentenceWords = wordCount / sentenceCount;

    // Punctuation intensity
    final int exclamationCount = '!'.allMatches(text).length;
    final int questionCount = '?'.allMatches(text).length;
    final int ellipsisCount = _ellipsisRegex.allMatches(text).length;
    final bool hasEllipsis = ellipsisCount > 0;

    final double punctuationIntensity =
        ((exclamationCount * 0.32) +
                (questionCount * 0.18) +
                (ellipsisCount * 0.24))
            .clamp(0.0, 1.0);

    // Dialogue ratio (quotes + dialogue dash lines + speech verbs)
    int quotedChars = 0;
    for (final RegExpMatch match in _quotedSpanRegex.allMatches(text)) {
      quotedChars += match.end - match.start;
    }
    final bool hasQuoteMarker = PacingDefaults.dialogueQuoteMarkers.any(
      (String marker) => text.contains(marker),
    );
    final bool hasDialogueDash = _dialogueDashLineRegex.hasMatch(text);
    final int nonWsLength = text.replaceAll(RegExp(r'\s+'), '').length;
    final double dialogueRatio = nonWsLength > 0
        ? (quotedChars / nonWsLength).clamp(0.0, 1.0)
        : 0.0;

    int dialogueVerbHits = 0;
    for (final String verb in PacingDefaults.dialogueVerbs) {
      if (wordCounts.containsKey(verb)) {
        dialogueVerbHits++;
      }
    }

    // Score lexicon moods using exact word tokens + phrase boundaries.
    final Map<NarrationMood, double> scores = <NarrationMood, double>{
      NarrationMood.calm: 0.0,
      NarrationMood.dialogue: 0.0,
      NarrationMood.romantic: 0.0,
      NarrationMood.tense: 0.0,
      NarrationMood.action: 0.0,
      NarrationMood.emotional: 0.0,
    };

    for (final MapEntry<NarrationMood, Set<String>> entry
        in PacingDefaults.moodKeywords.entries) {
      double lexiconScore = 0.0;
      for (final String keyword in entry.value) {
        if (keyword.contains(' ')) {
          final RegExp phraseRegex = RegExp(
            r'\b' + RegExp.escape(keyword) + r'\b',
          );
          final int hits = phraseRegex.allMatches(lower).length;
          if (hits > 0) {
            lexiconScore += 1.35 + math.min(hits - 1, 2) * 0.35;
          }
        } else {
          final int hits = wordCounts[keyword] ?? 0;
          if (hits > 0) {
            lexiconScore += 1.15 + math.min(hits - 1, 2) * 0.30;
          }
        }
      }
      scores[entry.key] = lexiconScore;
    }

    // Dialogue scoring
    double dialogueScore = 0.0;
    if (dialogueRatio >= 0.22) {
      dialogueScore += 1.55 + dialogueRatio * 2.1;
    } else if (hasQuoteMarker && dialogueVerbHits > 0) {
      dialogueScore += 1.45;
    } else if (hasDialogueDash) {
      dialogueScore += 1.55;
    }
    if (dialogueVerbHits > 0 && (hasQuoteMarker || hasDialogueDash)) {
      dialogueScore += math.min(dialogueVerbHits, 3) * 0.45;
    }
    scores[NarrationMood.dialogue] = dialogueScore;

    // Cadence & punctuation reinforcements
    if (exclamationCount > 0) {
      final double exBoost = math.min(exclamationCount, 3) * 0.55;
      if (avgSentenceWords <= 10.0) {
        scores[NarrationMood.action] =
            (scores[NarrationMood.action] ?? 0.0) + exBoost;
      } else if ((scores[NarrationMood.action] ?? 0.0) > 0) {
        scores[NarrationMood.action] =
            (scores[NarrationMood.action] ?? 0.0) + exBoost * 0.7;
      } else {
        scores[NarrationMood.tense] =
            (scores[NarrationMood.tense] ?? 0.0) + exBoost * 0.45;
      }
    }

    if (sentenceCount >= 3 && avgSentenceWords <= 7.5 && wordCount >= 8) {
      scores[NarrationMood.action] =
          (scores[NarrationMood.action] ?? 0.0) + 0.75;
    }

    if (hasEllipsis) {
      scores[NarrationMood.tense] =
          (scores[NarrationMood.tense] ?? 0.0) +
          math.min(ellipsisCount, 3) * 0.55;
    }
    if (questionCount > 0 && dialogueScore < 1.0) {
      scores[NarrationMood.tense] =
          (scores[NarrationMood.tense] ?? 0.0) +
          math.min(questionCount, 2) * 0.35;
    }

    return _SegmentFeatures(
      moodScores: scores,
      punctuationIntensity: punctuationIntensity,
      hasEllipsis: hasEllipsis,
      exclamationCount: exclamationCount,
    );
  }
}

class _SegmentFeatures {
  const _SegmentFeatures({
    required this.moodScores,
    required this.punctuationIntensity,
    required this.hasEllipsis,
    required this.exclamationCount,
  });

  static const _SegmentFeatures empty = _SegmentFeatures(
    moodScores: <NarrationMood, double>{},
    punctuationIntensity: 0.0,
    hasEllipsis: false,
    exclamationCount: 0,
  );

  final Map<NarrationMood, double> moodScores;
  final double punctuationIntensity;
  final bool hasEllipsis;
  final int exclamationCount;
}
