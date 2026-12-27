import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';

/// A single sentence, clause, dialogue, or ellipsis prosody unit within a
/// paragraph, carrying exact character bounds into the original segment string
/// plus expressive speaking-rate, pitch, and breath-pause adjustments.
@immutable
class ProsodyChunk {
  const ProsodyChunk({
    required this.text,
    required this.startOffset,
    required this.endOffset,
    this.rateDelta = 0.0,
    this.pitchDelta = 0.0,
    this.pauseAfterMs = 0,
  });

  final String text;
  final int startOffset;
  final int endOffset;
  final double rateDelta;
  final double pitchDelta;
  final int pauseAfterMs;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ProsodyChunk &&
        other.text == text &&
        other.startOffset == startOffset &&
        other.endOffset == endOffset &&
        other.rateDelta == rateDelta &&
        other.pitchDelta == pitchDelta &&
        other.pauseAfterMs == pauseAfterMs;
  }

  @override
  int get hashCode => Object.hash(
    text,
    startOffset,
    endOffset,
    rateDelta,
    pitchDelta,
    pauseAfterMs,
  );

  @override
  String toString() =>
      'ProsodyChunk($startOffset..$endOffset, rateDelta: $rateDelta, pitchDelta: $pitchDelta, pause: ${pauseAfterMs}ms, "$text")';
}

/// Pure-Dart storytelling prosody chunker giving offline Android TTS natural
/// cadence, clause breath pauses for long sentences (>110 chars), and clear
/// contrast between descriptive narration, dialogue, questions, exclamations,
/// and suspenseful ellipses while preserving exact `startOffset..endOffset`
/// alignment for word highlighting.
abstract final class ProsodyChunker {
  static const double maxRateDelta = 0.15;
  static const int longSentenceThresholdChars = 110;
  static const int minClauseChunkChars = 24;

  static const Set<String> _abbreviations = <String>{
    'mr',
    'mrs',
    'ms',
    'dr',
    'prof',
    'st',
    'sr',
    'jr',
    'no',
    'hal',
    'hlm',
    'rp',
    'drs',
    'ir',
    'hj',
    'kh',
    'ny',
    'tn',
    'etc',
    'vs',
    'dll',
    'dsb',
    'dst',
    'dkk',
  };

  static final RegExp _trailingEllipsisRegex = RegExp(
    r'(?:\.{3,}|…)\s*["”»’\)\]]*$',
  );
  static final RegExp _trailingQuestionRegex = RegExp(r'\?\s*["”»’\)\]]*$');
  static final RegExp _trailingExclamationRegex = RegExp(r'!\s*["”»’\)\]]*$');
  static final RegExp _trailingClauseRegex = RegExp(r'(?:,|;|—|–)\s*$');
  static final RegExp _quotedDialogueRegex = RegExp(
    r'^(?:["“«].*["”»]|["“«].+|.+["”»])$',
    dotAll: true,
  );

  /// Splits [segmentText] into ordered [ProsodyChunk]s with exact
  /// `[startOffset, endOffset)` bounds into [segmentText].
  static List<ProsodyChunk> chunk(
    String segmentText, {
    NarrationMood? mood,
  }) {
    if (segmentText.trim().isEmpty) {
      return const <ProsodyChunk>[];
    }

    final List<({int start, int end})> sentenceSpans = _findRawSpans(
      segmentText,
    );
    final List<({int start, int end, bool isClauseSplit})> refinedSpans =
        <({int start, int end, bool isClauseSplit})>[];

    for (final ({int start, int end}) span in sentenceSpans) {
      final ({int start, int end})? trimmed = _trimSpan(
        segmentText,
        span.start,
        span.end,
      );
      if (trimmed == null) continue;
      final int spanLen = trimmed.end - trimmed.start;
      if (spanLen > longSentenceThresholdChars) {
        refinedSpans.addAll(
          _splitLongSentenceIntoClauses(
            segmentText,
            trimmed.start,
            trimmed.end,
          ),
        );
      } else {
        refinedSpans.add((
          start: trimmed.start,
          end: trimmed.end,
          isClauseSplit: false,
        ));
      }
    }

    final List<ProsodyChunk> chunks = <ProsodyChunk>[];
    for (final ({int start, int end, bool isClauseSplit}) span
        in refinedSpans) {
      final ({int start, int end})? trimmed = _trimSpan(
        segmentText,
        span.start,
        span.end,
      );
      if (trimmed == null) continue;
      final String slice = segmentText.substring(trimmed.start, trimmed.end);
      chunks.add(
        _buildChunk(
          slice,
          startOffset: trimmed.start,
          endOffset: trimmed.end,
          isClauseSplit: span.isClauseSplit,
          mood: mood,
        ),
      );
    }

    if (chunks.isEmpty) {
      final String trimmed = segmentText.trim();
      final int start = math.max(0, segmentText.indexOf(trimmed));
      chunks.add(
        _buildChunk(
          trimmed,
          startOffset: start,
          endOffset: start + trimmed.length,
          isClauseSplit: false,
          mood: mood,
        ),
      );
    }

    return chunks;
  }

  /// Splits a long narrative sentence (>110 chars) at natural mid-sentence
  /// clause pauses (`, `, `; `, `—`, ` – `) while preserving exact offsets.
  static List<({int start, int end, bool isClauseSplit})>
  _splitLongSentenceIntoClauses(String text, int start, int end) {
    final List<int> splitEnds = <int>[];
    int cursor = start;

    while (end - cursor > longSentenceThresholdChars) {
      int? bestBreak;
      final int searchStart = cursor + minClauseChunkChars;
      final int idealMax = math.min(
        end - minClauseChunkChars,
        cursor + longSentenceThresholdChars,
      );

      for (int i = searchStart; i < idealMax; i++) {
        final int? breakEnd = _clauseBreakEndAt(text, i, end);
        if (breakEnd != null) {
          bestBreak = breakEnd;
        }
      }

      // If no clause marker appeared before 110 chars, scan forward to the
      // first natural clause pause before giving up.
      if (bestBreak == null) {
        for (int i = idealMax; i < end - minClauseChunkChars; i++) {
          final int? breakEnd = _clauseBreakEndAt(text, i, end);
          if (breakEnd != null) {
            bestBreak = breakEnd;
            break;
          }
        }
      }

      if (bestBreak == null || bestBreak <= cursor || bestBreak >= end) {
        break;
      }

      splitEnds.add(bestBreak);
      cursor = bestBreak;
      while (cursor < end && _isWhitespace(text.codeUnitAt(cursor))) {
        cursor++;
      }
    }

    if (splitEnds.isEmpty) {
      return <({int start, int end, bool isClauseSplit})>[
        (start: start, end: end, isClauseSplit: false),
      ];
    }

    final List<({int start, int end, bool isClauseSplit})> result =
        <({int start, int end, bool isClauseSplit})>[];
    int segStart = start;
    for (final int splitEnd in splitEnds) {
      result.add((start: segStart, end: splitEnd, isClauseSplit: true));
      segStart = splitEnd;
    }
    if (segStart < end) {
      result.add((start: segStart, end: end, isClauseSplit: false));
    }
    return result;
  }

  static int? _clauseBreakEndAt(String text, int index, int limit) {
    final String ch = text[index];
    if ((ch == ',' || ch == ';') &&
        index + 1 < limit &&
        _isWhitespace(text.codeUnitAt(index + 1))) {
      return index + 1;
    }
    if (ch == '—') {
      return index + 1;
    }
    if (ch == '–' &&
        index > 0 &&
        index + 1 < limit &&
        _isWhitespace(text.codeUnitAt(index - 1)) &&
        _isWhitespace(text.codeUnitAt(index + 1))) {
      return index + 1;
    }
    return null;
  }

  static ({int start, int end})? _trimSpan(String text, int start, int end) {
    int s = start;
    int e = end;
    while (s < e && _isWhitespace(text.codeUnitAt(s))) {
      s++;
    }
    while (e > s && _isWhitespace(text.codeUnitAt(e - 1))) {
      e--;
    }
    if (e <= s) return null;
    return (start: s, end: e);
  }

  static List<({int start, int end})> _findRawSpans(String text) {
    final List<({int start, int end})> spans = <({int start, int end})>[];
    final int len = text.length;
    int chunkStart = 0;
    bool inDoubleQuote = false;
    bool inCurlyQuote = false;
    bool inGuillemet = false;

    int i = 0;
    while (i < len) {
      final String ch = text[i];

      if (!inDoubleQuote &&
          !inCurlyQuote &&
          !inGuillemet &&
          (ch == '“' || ch == '"' || ch == '«')) {
        final String before = text.substring(chunkStart, i).trimRight();
        if (before.isNotEmpty &&
            (before.endsWith('.') ||
                before.endsWith('!') ||
                before.endsWith('?') ||
                before.endsWith(':') ||
                before.endsWith('…'))) {
          spans.add((start: chunkStart, end: i));
          chunkStart = i;
        }
      }

      if (ch == '“') {
        inCurlyQuote = true;
        i++;
        continue;
      }
      if (ch == '”' && inCurlyQuote) {
        inCurlyQuote = false;
        i++;
        if (i < len && _isBoundaryAfterClosingQuote(text, chunkStart, i)) {
          spans.add((start: chunkStart, end: i));
          chunkStart = i;
        }
        continue;
      }
      if (ch == '«') {
        inGuillemet = true;
        i++;
        continue;
      }
      if (ch == '»' && inGuillemet) {
        inGuillemet = false;
        i++;
        if (i < len && _isBoundaryAfterClosingQuote(text, chunkStart, i)) {
          spans.add((start: chunkStart, end: i));
          chunkStart = i;
        }
        continue;
      }
      if (ch == '"') {
        if (!inDoubleQuote) {
          inDoubleQuote = true;
          i++;
          continue;
        } else {
          inDoubleQuote = false;
          i++;
          if (i < len && _isBoundaryAfterClosingQuote(text, chunkStart, i)) {
            spans.add((start: chunkStart, end: i));
            chunkStart = i;
          }
          continue;
        }
      }

      if (ch == '\n') {
        if (i > chunkStart) {
          spans.add((start: chunkStart, end: i));
        }
        chunkStart = i + 1;
        inDoubleQuote = false;
        inCurlyQuote = false;
        inGuillemet = false;
        i++;
        continue;
      }

      if (ch == '…') {
        int end = i + 1;
        while (end < len && text[end] == '…') {
          end++;
        }
        end = _consumeClosingPunctuation(text, end, (String c) {
          if (c == '”') inCurlyQuote = false;
          if (c == '»') inGuillemet = false;
          if (c == '"') inDoubleQuote = false;
        });
        if (!inDoubleQuote && !inCurlyQuote && !inGuillemet) {
          spans.add((start: chunkStart, end: end));
          chunkStart = end;
          i = end;
          continue;
        }
        i = end;
        continue;
      }

      if (ch == '.' && i + 2 < len && text[i + 1] == '.' && text[i + 2] == '.') {
        int end = i + 3;
        while (end < len && text[end] == '.') {
          end++;
        }
        end = _consumeClosingPunctuation(text, end, (String c) {
          if (c == '”') inCurlyQuote = false;
          if (c == '»') inGuillemet = false;
          if (c == '"') inDoubleQuote = false;
        });
        if (!inDoubleQuote && !inCurlyQuote && !inGuillemet) {
          spans.add((start: chunkStart, end: end));
          chunkStart = end;
          i = end;
          continue;
        }
        i = end;
        continue;
      }

      if (ch == '.' || ch == '!' || ch == '?') {
        if (ch == '.' && _isNonSentencePeriod(text, i)) {
          i++;
          continue;
        }
        int end = i + 1;
        while (end < len && (text[end] == '!' || text[end] == '?')) {
          end++;
        }
        final bool hadQuoteOpen = inDoubleQuote || inCurlyQuote || inGuillemet;
        end = _consumeClosingPunctuation(text, end, (String c) {
          if (c == '”') inCurlyQuote = false;
          if (c == '»') inGuillemet = false;
          if (c == '"') inDoubleQuote = false;
        });

        final bool quoteStillOpen = inDoubleQuote || inCurlyQuote || inGuillemet;
        final bool followedBySpaceOrEnd =
            end >= len || _isWhitespace(text.codeUnitAt(end));

        if (followedBySpaceOrEnd &&
            (!quoteStillOpen || (hadQuoteOpen && (end - chunkStart) > 160))) {
          spans.add((start: chunkStart, end: end));
          chunkStart = end;
          i = end;
          continue;
        }
        i = end;
        continue;
      }

      i++;
    }

    if (chunkStart < len) {
      spans.add((start: chunkStart, end: len));
    }
    return spans;
  }

  static bool _isBoundaryAfterClosingQuote(
    String text,
    int chunkStart,
    int afterQuoteIndex,
  ) {
    final String inside = text.substring(chunkStart, afterQuoteIndex).trim();
    if (inside.length < 3) return false;
    final String prev = inside[inside.length - 2];
    if (prev == '.' || prev == '!' || prev == '?' || prev == '…' || prev == ',') {
      return afterQuoteIndex >= text.length ||
          _isWhitespace(text.codeUnitAt(afterQuoteIndex));
    }
    return false;
  }

  static int _consumeClosingPunctuation(
    String text,
    int index,
    void Function(String closedChar) onQuoteClosed,
  ) {
    int end = index;
    while (end < text.length) {
      final String c = text[end];
      if (c == '”' || c == '"' || c == '»' || c == '’' || c == ')' || c == ']') {
        onQuoteClosed(c);
        end++;
      } else {
        break;
      }
    }
    return end;
  }

  static bool _isNonSentencePeriod(String text, int dotIndex) {
    if (dotIndex > 0 &&
        dotIndex + 1 < text.length &&
        _isDigit(text.codeUnitAt(dotIndex - 1)) &&
        _isDigit(text.codeUnitAt(dotIndex + 1))) {
      return true;
    }

    int wordStart = dotIndex - 1;
    while (wordStart >= 0 && _isAsciiLetter(text.codeUnitAt(wordStart))) {
      wordStart--;
    }
    final String word = text
        .substring(wordStart + 1, dotIndex)
        .toLowerCase();
    if (word.isNotEmpty && _abbreviations.contains(word)) {
      return true;
    }
    if (word.length == 1 &&
        dotIndex + 2 < text.length &&
        _isWhitespace(text.codeUnitAt(dotIndex + 1))) {
      return true;
    }
    return false;
  }

  static ProsodyChunk _buildChunk(
    String text, {
    required int startOffset,
    required int endOffset,
    required bool isClauseSplit,
    NarrationMood? mood,
  }) {
    final bool hasEllipsis = _trailingEllipsisRegex.hasMatch(text);
    final bool isQuestion = _trailingQuestionRegex.hasMatch(text);
    final bool isExclamation = _trailingExclamationRegex.hasMatch(text);
    final bool isDialogue = _quotedDialogueRegex.hasMatch(text);
    final bool isClause = isClauseSplit || _trailingClauseRegex.hasMatch(text);

    double rateDelta;
    double pitchDelta = 0.0;
    int pauseAfterMs;

    if (hasEllipsis) {
      rateDelta = -0.06;
      pauseAfterMs = 350;
    } else if (isExclamation) {
      rateDelta = 0.05;
      pitchDelta = 0.04;
      pauseAfterMs = 240;
    } else if (isQuestion) {
      rateDelta = 0.0;
      pitchDelta = 0.06;
      pauseAfterMs = 230;
    } else if (isDialogue) {
      rateDelta = 0.03;
      pitchDelta = 0.04;
      pauseAfterMs = 210;
    } else if (isClause) {
      rateDelta = -0.03;
      pauseAfterMs = 110;
    } else {
      // Descriptive narrative sentence: slightly calmer, unhurried storytelling cadence.
      rateDelta = -0.03;
      pauseAfterMs = 185;
    }

    if (isDialogue && (isQuestion || isExclamation || hasEllipsis)) {
      rateDelta += 0.02;
      pitchDelta += 0.02;
      pauseAfterMs = math.max(pauseAfterMs, 210);
    }

    if (mood == NarrationMood.romantic || mood == NarrationMood.emotional) {
      pitchDelta -= 0.03;
    } else if (mood == NarrationMood.tense) {
      pauseAfterMs += 40;
    }

    return ProsodyChunk(
      text: text,
      startOffset: startOffset,
      endOffset: endOffset,
      rateDelta: rateDelta.clamp(-maxRateDelta, maxRateDelta).toDouble(),
      pitchDelta: AppLimits.clampPitchAdjustment(pitchDelta),
      pauseAfterMs: AppLimits.clampPauseMs(pauseAfterMs),
    );
  }

  static bool _isWhitespace(int codeUnit) =>
      codeUnit == 0x20 ||
      codeUnit == 0x09 ||
      codeUnit == 0x0A ||
      codeUnit == 0x0D ||
      codeUnit == 0x00A0;

  static bool _isDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

  static bool _isAsciiLetter(int codeUnit) =>
      (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
      (codeUnit >= 0x61 && codeUnit <= 0x7A);
}
