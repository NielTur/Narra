import 'package:narra/features/reader/domain/text_segment.dart';

/// Represents a heuristically detected chapter or section heading in a book.
class ChapterEntry {
  const ChapterEntry({
    required this.title,
    required this.segmentIndex,
    this.pageNumber,
  });

  final String title;

  /// Zero-based index into the book's ordered [TextSegment] list.
  final int segmentIndex;

  /// One-based source PDF page number, if available.
  final int? pageNumber;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChapterEntry &&
        other.title == title &&
        other.segmentIndex == segmentIndex &&
        other.pageNumber == pageNumber;
  }

  @override
  int get hashCode => Object.hash(title, segmentIndex, pageNumber);

  @override
  String toString() =>
      'ChapterEntry(title: $title, segmentIndex: $segmentIndex, page: $pageNumber)';
}

/// Heuristic chapter/section detector for extracted PDF [TextSegment]s.
///
/// Per PRD Section 10.2, NARRA never assumes every PDF contains recognizable
/// chapter headings; when no reliable headings are found, [detect] returns an
/// empty list gracefully.
abstract final class ChapterDetector {
  static final RegExp _explicitChapterPattern = RegExp(
    r'^(?:bab|bagian|buku|jilid|chapter|part|section|book|act|scene|pasal|episode)'
    r'(?:\s+(?:\d{1,4}|[ivxlcdm]{1,7}|satu|dua|tiga|empat|lima|enam|tujuh|delapan|sembilan|sepuluh|'
    r'one|two|three|four|five|six|seven|eight|nine|ten))'
    r'(?:(?:\s*[:.\-–—]\s*|\s+).*)?$',
    caseSensitive: false,
  );

  static final RegExp _standaloneSectionPattern = RegExp(
    r'^(?:prolog|prologue|epilog|epilogue|pendahuluan|pengantar|'
    r'kata\s+pengantar|prakata|daftar\s+isi|penutup|kesimpulan|lampiran|'
    r'glosarium|bibliografi|referensi|preface|foreword|introduction|'
    r'afterword|conclusion|appendix|interlude|intermezzo|acknowledg(?:e)?ments?)'
    r'(?:\s*[:.\-–—]\s*.*)?$',
    caseSensitive: false,
  );

  static final RegExp _numberedHeadingPattern = RegExp(
    r'^(?:[IVXLCDM]{1,6}|\d{1,2})\s*[:.\-–—]\s+[A-Za-zÀ-ÿ][^\n]{2,64}$',
  );

  static final RegExp _letterPattern = RegExp(r'[A-Za-zÀ-ÿ]');
  static final RegExp _multiWhitespace = RegExp(r'\s+');
  static final RegExp _leadingQuoteOrDialogue = RegExp(r'''^["'“”‘’«»—–-]''');

  static List<ChapterEntry> detect(List<TextSegment> segments) {
    if (segments.isEmpty) {
      return const <ChapterEntry>[];
    }

    final List<_DetectedCandidate> candidates = <_DetectedCandidate>[];
    int? previousPage;

    for (int i = 0; i < segments.length; i++) {
      final TextSegment segment = segments[i];
      final bool isStartOfNewPage =
          segment.pageNumber != null && segment.pageNumber != previousPage;
      previousPage = segment.pageNumber ?? previousPage;

      final _DetectedCandidate? candidate = _classifySegment(
        segment: segment,
        index: i,
        isStartOfNewPage: isStartOfNewPage,
      );
      if (candidate != null) {
        candidates.add(candidate);
      }
    }

    if (candidates.isEmpty) {
      return const <ChapterEntry>[];
    }

    // Safeguard: if a document has heavy ALL-CAPS formatting throughout (e.g.
    // noisy extraction), drop uppercase-only heuristics while keeping explicit
    // chapter/section headings.
    final int uppercaseCount = candidates
        .where((_DetectedCandidate c) => c.kind == _HeadingKind.uppercase)
        .length;
    final bool suppressUppercaseNoise =
        segments.length >= 10 && (uppercaseCount / segments.length) > 0.35;

    final List<ChapterEntry> results = <ChapterEntry>[];
    String? lastNormalizedTitle;

    for (final _DetectedCandidate c in candidates) {
      if (suppressUppercaseNoise && c.kind == _HeadingKind.uppercase) {
        continue;
      }
      final String normalized = c.title.toLowerCase();
      if (normalized == lastNormalizedTitle &&
          results.isNotEmpty &&
          (c.segmentIndex - results.last.segmentIndex) <= 1) {
        continue;
      }
      lastNormalizedTitle = normalized;
      results.add(
        ChapterEntry(
          title: c.title,
          segmentIndex: c.segmentIndex,
          pageNumber: c.pageNumber,
        ),
      );
    }

    return List<ChapterEntry>.unmodifiable(results);
  }

  static _DetectedCandidate? _classifySegment({
    required TextSegment segment,
    required int index,
    required bool isStartOfNewPage,
  }) {
    if (segment.isFootnote) return null;
    final String raw = segment.content.trim();
    if (raw.isEmpty) return null;

    final List<String> lines = raw
        .split(RegExp(r'\r?\n'))
        .map((String line) => line.trim())
        .where((String line) => line.isNotEmpty)
        .toList(growable: false);
    if (lines.isEmpty) return null;

    final String firstLine = _cleanTitle(lines.first);
    final bool isSingleShortBlock = lines.length == 1 && raw.length <= 95;
    final bool hasShortHeadingLead =
        lines.length >= 2 && firstLine.length <= 75;

    if (!isSingleShortBlock && !hasShortHeadingLead) {
      return null;
    }

    final String candidate = firstLine;
    if (candidate.length < 3 || candidate.length > 90) {
      return null;
    }
    if (_leadingQuoteOrDialogue.hasMatch(candidate)) {
      return null;
    }

    // 1. Explicit chapter / part / section markers (e.g. "Bab 1", "Chapter 2: The Storm")
    if (_explicitChapterPattern.hasMatch(candidate)) {
      if (_hasDisqualifyingSentenceEnding(candidate, allowPeriodAfterNumber: true)) {
        return null;
      }
      return _DetectedCandidate(
        title: candidate,
        segmentIndex: index,
        pageNumber: segment.pageNumber,
        kind: _HeadingKind.explicit,
      );
    }

    // 2. Standalone structural headings (e.g. "Prolog", "Epilogue", "Kata Pengantar")
    if (_standaloneSectionPattern.hasMatch(candidate)) {
      if (_hasDisqualifyingSentenceEnding(candidate)) {
        return null;
      }
      return _DetectedCandidate(
        title: candidate,
        segmentIndex: index,
        pageNumber: segment.pageNumber,
        kind: _HeadingKind.explicit,
      );
    }

    // 3. Numbered section titles (e.g. "1. Pendahuluan", "IV - Malam Panjang")
    if (isSingleShortBlock &&
        _numberedHeadingPattern.hasMatch(candidate) &&
        !_hasDisqualifyingSentenceEnding(candidate)) {
      final int wordCount = candidate.split(' ').length;
      if (wordCount >= 2 && wordCount <= 10) {
        return _DetectedCandidate(
          title: candidate,
          segmentIndex: index,
          pageNumber: segment.pageNumber,
          kind: _HeadingKind.numbered,
        );
      }
    }

    // 4. Short ALL-CAPS standalone headings (e.g. "AWAL PERJALANAN", "THE RETURN")
    if (_isShortUppercaseHeading(
      candidate: candidate,
      isSingleShortBlock: isSingleShortBlock,
      isStartOfNewPage: isStartOfNewPage,
    )) {
      return _DetectedCandidate(
        title: candidate,
        segmentIndex: index,
        pageNumber: segment.pageNumber,
        kind: _HeadingKind.uppercase,
      );
    }

    return null;
  }

  static bool _isShortUppercaseHeading({
    required String candidate,
    required bool isSingleShortBlock,
    required bool isStartOfNewPage,
  }) {
    if (!isSingleShortBlock && !isStartOfNewPage) return false;
    if (candidate.length < 4 || candidate.length > 60) return false;
    if (_hasDisqualifyingSentenceEnding(candidate)) return false;
    if (candidate.contains('"') ||
        candidate.contains('“') ||
        candidate.contains('”') ||
        candidate.contains('!') ||
        candidate.contains('?')) {
      return false;
    }

    final int letterCount = _letterPattern.allMatches(candidate).length;
    if (letterCount < 3) return false;

    final bool isAllUpper =
        candidate == candidate.toUpperCase() &&
        candidate != candidate.toLowerCase();
    if (!isAllUpper) return false;

    final int wordCount = candidate.split(' ').length;
    return wordCount >= 1 && wordCount <= 8;
  }

  static bool _hasDisqualifyingSentenceEnding(
    String text, {
    bool allowPeriodAfterNumber = false,
  }) {
    if (text.endsWith(',') ||
        text.endsWith(';') ||
        text.endsWith('?') ||
        text.endsWith('!')) {
      return true;
    }
    if (text.endsWith('.')) {
      if (allowPeriodAfterNumber && RegExp(r'\d\.$').hasMatch(text)) {
        return false;
      }
      return true;
    }
    return false;
  }

  static String _cleanTitle(String raw) {
    final String collapsed = raw.trim().replaceAll(_multiWhitespace, ' ');
    return collapsed.replaceFirst(RegExp(r'\s*[:\-–—]+\s*$'), '').trim();
  }
}

enum _HeadingKind { explicit, numbered, uppercase }

class _DetectedCandidate {
  const _DetectedCandidate({
    required this.title,
    required this.segmentIndex,
    required this.pageNumber,
    required this.kind,
  });

  final String title;
  final int segmentIndex;
  final int? pageNumber;
  final _HeadingKind kind;
}
