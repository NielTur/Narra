import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:uuid/uuid.dart';

/// Raw extracted text for a single PDF page (1-based [pageNumber]).
class ExtractedPage {
  const ExtractedPage({
    required this.pageNumber,
    required this.rawText,
  });

  final int pageNumber;
  final String rawText;
}

/// Output of [TextSegmenter.cleanPages] after stripping repeated
/// header/footer/watermark boilerplate, margin Roman/Arabic page numbers,
/// and attached leading page-number prefixes.
class CleanedPagesResult {
  const CleanedPagesResult({
    required this.pages,
    required this.removedBoilerplateLines,
    required this.removedRepeatedWatermark,
    this.removedLineCount = 0,
  });

  /// Cleaned pages retaining original 1-based [ExtractedPage.pageNumber]s.
  final List<ExtractedPage> pages;

  /// Distinct canonical lines identified as repeated header/footer/watermark
  /// boilerplate (appearing on >= 60% of pages and at least 3 pages).
  final Set<String> removedBoilerplateLines;

  /// True when at least one repeated watermark/header/footer boilerplate line
  /// was detected and stripped across pages.
  final bool removedRepeatedWatermark;

  /// Total number of boilerplate/page-number lines removed across all pages.
  final int removedLineCount;
}

/// Stateful streaming cleaner that removes OCR-noisy repeated watermarks,
/// headers/footers, margin Roman/Arabic page numbers, and attached leading
/// page-number prefixes across incremental batches of pages.
class IncrementalPageCleaner {
  IncrementalPageCleaner({
    this.totalDocumentPages = 0,
    Set<String> initialBoilerplateKeys = const <String>{},
  }) : _knownBoilerplateKeys = <String>{} {
    for (final String raw in initialBoilerplateKeys) {
      final String display = TextSegmenter._normalizeLineDisplay(raw);
      if (display.isEmpty) continue;
      final String key = TextSegmenter._normalizeBoilerplateKey(display);
      if (key.isNotEmpty) {
        _knownBoilerplateKeys.add(key);
        _knownBoilerplateDisplayLines.add(display);
      }
    }
  }

  final int totalDocumentPages;
  int _seenPagesCount = 0;
  final Map<String, int> _keyPageFrequency = <String, int>{};
  final Map<String, Map<String, int>> _keyDisplayCounts =
      <String, Map<String, int>>{};
  final Set<String> _knownBoilerplateKeys;
  final Set<String> _knownBoilerplateDisplayLines = <String>{};

  /// Canonical boilerplate comparison keys learned so far across batches.
  Set<String> get knownBoilerplateKeys =>
      Set<String>.unmodifiable(_knownBoilerplateKeys);

  /// Human-readable display lines for learned boilerplate keys.
  Set<String> get knownBoilerplateLines =>
      Set<String>.unmodifiable(_knownBoilerplateDisplayLines);

  /// Cleans [batchPages] incrementally while accumulating boilerplate
  /// statistics for subsequent batches (including short tail batches).
  CleanedPagesResult cleanBatch(List<ExtractedPage> batchPages) {
    if (batchPages.isEmpty) {
      return const CleanedPagesResult(
        pages: <ExtractedPage>[],
        removedBoilerplateLines: <String>{},
        removedRepeatedWatermark: false,
      );
    }

    final List<List<String>> splitPages = <List<String>>[];
    final Map<String, int> batchKeyFrequency = <String, int>{};

    for (final ExtractedPage page in batchPages) {
      final List<String> lines = TextSegmenter._splitNormalizedRawLines(
        page.rawText,
      );
      splitPages.add(lines);

      final Set<String> seenKeysOnPage = <String>{};
      for (final String line in lines) {
        final String display = TextSegmenter._normalizeLineDisplay(line);
        if (display.isEmpty) continue;
        final String key = TextSegmenter._normalizeBoilerplateKey(display);
        if (key.isEmpty) continue;

        final Map<String, int> displayMap = _keyDisplayCounts.putIfAbsent(
          key,
          () => <String, int>{},
        );
        displayMap[display] = (displayMap[display] ?? 0) + 1;

        if (seenKeysOnPage.add(key)) {
          _keyPageFrequency[key] = (_keyPageFrequency[key] ?? 0) + 1;
          batchKeyFrequency[key] = (batchKeyFrequency[key] ?? 0) + 1;
        }
      }
    }

    _seenPagesCount += batchPages.length;

    // 1. Update learned boilerplate keys from cumulative frequency.
    if (_seenPagesCount >= TextSegmenter._minPagesForBoilerplateDetection) {
      for (final MapEntry<String, int> entry in _keyPageFrequency.entries) {
        final int count = entry.value;
        if (count >= TextSegmenter._minBoilerplatePageFrequency &&
            (count / _seenPagesCount) >=
                TextSegmenter._boilerplatePageRatioThreshold) {
          if (_knownBoilerplateKeys.add(entry.key)) {
            _knownBoilerplateDisplayLines.add(
              TextSegmenter._selectCanonicalDisplay(
                _keyDisplayCounts[entry.key]!,
                entry.key,
              ),
            );
          }
        }
      }
    }

    // 2. Also detect strong boilerplate appearing across the current batch
    //    (prevents blank cover/frontmatter batches from diluting detection).
    if (batchPages.length >= TextSegmenter._minPagesForBoilerplateDetection) {
      for (final MapEntry<String, int> entry in batchKeyFrequency.entries) {
        final int count = entry.value;
        if (count >= TextSegmenter._minBoilerplatePageFrequency &&
            (count / batchPages.length) >=
                TextSegmenter._boilerplatePageRatioThreshold) {
          if (_knownBoilerplateKeys.add(entry.key)) {
            _knownBoilerplateDisplayLines.add(
              TextSegmenter._selectCanonicalDisplay(
                _keyDisplayCounts[entry.key]!,
                entry.key,
              ),
            );
          }
        }
      }
    }

    final bool isMultiPageDoc =
        totalDocumentPages >= TextSegmenter._minPagesForBoilerplateDetection ||
        _seenPagesCount >= TextSegmenter._minPagesForBoilerplateDetection ||
        batchPages.length >= TextSegmenter._minPagesForBoilerplateDetection;

    int removedLineCount = 0;
    bool removedRepeatedWatermark = false;
    final Set<String> batchRemovedDisplayLines = <String>{};
    final List<ExtractedPage> cleanedPages = <ExtractedPage>[];

    for (int i = 0; i < batchPages.length; i++) {
      final ExtractedPage original = batchPages[i];
      final List<String> lines = splitPages[i];
      final List<String> keptLines = <String>[];

      for (final String line in lines) {
        final String trimmed = line
            .replaceAll(TextSegmenter._multiSpace, ' ')
            .trim();
        if (trimmed.isEmpty) {
          keptLines.add('');
          continue;
        }

        final String display = trimmed.toLowerCase();
        final String key = TextSegmenter._normalizeBoilerplateKey(display);

        if (_knownBoilerplateKeys.contains(key)) {
          removedLineCount++;
          removedRepeatedWatermark = true;
          final Map<String, int>? counts = _keyDisplayCounts[key];
          batchRemovedDisplayLines.add(
            counts != null
                ? TextSegmenter._selectCanonicalDisplay(counts, display)
                : display,
          );
          continue;
        }
        if (isMultiPageDoc && TextSegmenter._isExplicitPageNumberLine(trimmed)) {
          removedLineCount++;
          continue;
        }
        keptLines.add(trimmed);
      }

      removedLineCount += TextSegmenter._stripMarginPageNumbers(keptLines);
      TextSegmenter._stripLeadingPagePrefixFromFirstLine(
        keptLines,
        pageNumber: original.pageNumber,
      );

      cleanedPages.add(
        ExtractedPage(
          pageNumber: original.pageNumber,
          rawText: keptLines.join('\n'),
        ),
      );
    }

    return CleanedPagesResult(
      pages: List<ExtractedPage>.unmodifiable(cleanedPages),
      removedBoilerplateLines: Set<String>.unmodifiable(
        batchRemovedDisplayLines,
      ),
      removedRepeatedWatermark: removedRepeatedWatermark,
      removedLineCount: removedLineCount,
    );
  }
}

/// Normalizes extracted PDF/OCR text, cleans watermarks and page numbers,
/// separates footer footnotes, and splits content into TTS-friendly
/// [TextSegment]s targeting [AppLimits.segmentTargetMinChars]..
/// [AppLimits.segmentTargetMaxChars] characters while strictly enforcing
/// [AppLimits.segmentHardMaxChars].
class TextSegmenter {
  TextSegmenter({
    this.targetMinChars = AppLimits.segmentTargetMinChars,
    this.targetMaxChars = AppLimits.segmentTargetMaxChars,
    this.hardMaxChars = AppLimits.segmentHardMaxChars,
    String Function()? idGenerator,
    DateTime Function()? clock,
  }) : assert(targetMinChars > 0),
       assert(targetMaxChars >= targetMinChars),
       assert(hardMaxChars >= targetMaxChars),
       _idGenerator = idGenerator ?? const Uuid().v4,
       _clock = clock ?? (() => DateTime.now().toUtc());

  final int targetMinChars;
  final int targetMaxChars;
  final int hardMaxChars;
  final String Function() _idGenerator;
  final DateTime Function() _clock;

  static final RegExp _unicodeHorizontalSpaces = RegExp(
    r'[\t\u00A0\u1680\u2000-\u200A\u202F\u205F\u3000]+',
  );
  static final RegExp _invisibleNoise = RegExp(r'[\u00AD\u200B\uFEFF]');
  static final RegExp _multiSpace = RegExp(r' {2,}');
  static final RegExp _nonAlnum = RegExp(r'[^a-z0-9]+');

  /// Unambiguous explicit page-number labels (can be stripped anywhere in multi-page docs).
  static final RegExp _explicitPageNumberPattern = RegExp(
    r'^(?:'
    r'[-–—•·|~\[\(]\s*\d{1,5}\s*[-–—•·|~\)\]]'
    r'|[-–—•·|~\[\(]\s*(?:c)?(?:xc|xl|l?x{0,3})(?:ix|iv|v?i{0,3})\s*[-–—•·|~\)\]]'
    r'|\d{1,5}\s*(?:/|of|dari)\s*\d{1,5}'
    r'|(?:page|pg\.?|halaman|hal\.?|hlm\.?)\s*\d{1,5}(?:\s*(?:/|of|dari)\s*\d{1,5})?'
    r')$',
    caseSensitive: false,
  );

  /// Bare Arabic page numbers (1..99999) stripped at page top/bottom margins.
  static final RegExp _bareArabicPageNumberPattern = RegExp(r'^\d{1,5}$');

  /// Valid Roman numerals 1..199 (excludes words like `di` = 501, `mix` = 1009, `dim` = 509).
  static final RegExp _romanNumeral1To199Pattern = RegExp(
    r'^(?=[clxvi])(?:c)?(?:xc|xl|l?x{0,3})(?:ix|iv|v?i{0,3})$',
    caseSensitive: false,
  );

  static final RegExp _leadingTokenPattern = RegExp(r'^([A-Za-z]+|\d{1,4})\s+(.+)$');
  static final RegExp _openingQuotePattern = RegExp(r'^[“"«‘]');
  static final RegExp _uppercaseStartPattern = RegExp(r'^[A-ZÀ-ÖØ-Þ]');

  // Footnote detection patterns
  static final RegExp _footnoteDividerPattern = RegExp(r'^[_—–\-=]{3,}$');
  static final RegExp _superscriptFootnoteStart = RegExp(
    r'^([¹²³⁴⁵⁶⁷⁸⁹⁰]+)\s*(\S.*)$',
  );
  static final RegExp _symbolFootnoteStart = RegExp(
    r'^(\*(?!\s*\*)|[†‡§])\s*(\S.*)$',
  );
  static final RegExp _bracketedFootnoteStart = RegExp(
    r'^\[(\d{1,2})\]\s+(\S.*)$',
  );
  static final RegExp _numberedFootnoteStart = RegExp(
    r'^(\d{1,2})(?:[.)])?\s+(\S.*)$',
  );
  static final RegExp _footnoteGlossCuePattern = RegExp(
    r'(?:'
    r'\((?:bahasa|bhs\.?|sunda|jawa|betawi|minang|melayu|bali|batak|madura|bugis|inggris|belanda|arab|latin|prancis|jepang|korea|mandarin|jerman|spanyol|italia|yunani|sanskerta|slang|idiom|istilah|ed\.?|pen\.?|penerj\.?|red\.?|catatan)[^)]*\)'
    r'|\b(?:artinya|berarti|maksudnya|catatan penerjemah|catatan editor|catatan penulis|bahasa sunda|bahasa jawa|bahasa inggris|bahasa arab|bahasa belanda|bahasa latin|translator\x27?s note|editor\x27?s note)\b'
    r')',
    caseSensitive: false,
  );
  static final RegExp _bodySuperscriptRefPattern = RegExp(r'[¹²³⁴⁵⁶⁷⁸⁹⁰]+');
  static final RegExp _bodyBracketRefPattern = RegExp(r'\[(\d{1,2})\]');
  static final RegExp _bodyAttachedDigitRefPattern = RegExp(
    r'[a-zA-Z”"»’\x27\.\!\?](\d{1,2})(?=[\s\.,;:!?”"»\)]|$)',
  );

  static const int _minPagesForBoilerplateDetection = 3;
  static const int _minBoilerplatePageFrequency = 3;
  static const double _boilerplatePageRatioThreshold = 0.60;
  static const int _maxFootnoteContinuationLines = 4;

  static final RegExp _dialogueStartPattern = RegExp(r'^[“"«—–]');
  static final RegExp _sentenceEndingLinePattern = RegExp(
    r'[.!?…][”"»’\x27\)\]]*$',
  );
  static final RegExp _sentenceStartCharPattern = RegExp(
    r'^[A-ZÀ-ÖØ-Þ0-9“"«\x27‘\(\[]',
  );
  static final Set<String> _commonAbbreviations = <String>{
    'mr.',
    'mrs.',
    'ms.',
    'dr.',
    'prof.',
    'sr.',
    'jr.',
    'st.',
    'vs.',
    'etc.',
    'e.g.',
    'i.e.',
    'no.',
    'vol.',
    'ch.',
    'hlm.',
    'hal.',
    'jl.',
    'tn.',
    'ny.',
    'sdr.',
    'sdri.',
    'dkk.',
    'dsb.',
    'dst.',
  };

  /// Normalizes whitespace while preserving all punctuation, quotation marks,
  /// dialogue turns, and paragraph structure (`\n\n` between paragraphs).
  static String normalizeWhitespace(String raw) {
    if (raw.isEmpty) return '';

    final String cleaned = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(_invisibleNoise, '')
        .replaceAll(_unicodeHorizontalSpaces, ' ');

    final List<String> rawLines = cleaned.split('\n');
    final List<String> paragraphs = <String>[];
    final StringBuffer currentParagraph = StringBuffer();
    String lastLineInParagraph = '';

    void flushParagraph() {
      final String text = currentParagraph
          .toString()
          .replaceAll(_multiSpace, ' ')
          .trim();
      if (text.isNotEmpty) {
        paragraphs.add(text);
      }
      currentParagraph.clear();
      lastLineInParagraph = '';
    }

    for (final String rawLine in rawLines) {
      final String line = rawLine.replaceAll(_multiSpace, ' ').trim();
      if (line.isEmpty) {
        flushParagraph();
        continue;
      }

      if (currentParagraph.isEmpty) {
        currentParagraph.write(line);
        lastLineInParagraph = line;
        continue;
      }

      // Preserve separate dialogue utterances even when separated by a single
      // newline in PDF extraction.
      final bool startsNewDialogue =
          _dialogueStartPattern.hasMatch(line) &&
          _sentenceEndingLinePattern.hasMatch(lastLineInParagraph);

      if (startsNewDialogue) {
        flushParagraph();
        currentParagraph.write(line);
        lastLineInParagraph = line;
      } else {
        currentParagraph
          ..write(' ')
          ..write(line);
        lastLineInParagraph = line;
      }
    }

    flushParagraph();
    return paragraphs.join('\n\n');
  }

  /// Strips repeated header/footer/watermark boilerplate (OCR-resilient for
  /// documents with `>= 3` pages), standalone Roman & Arabic page numbers in
  /// page top/bottom margins, and attached leading page-number prefixes on the
  /// first line of a page (e.g. `V “Kita harus kembali,”` -> `“Kita harus kembali,”`).
  static CleanedPagesResult cleanPages(List<ExtractedPage> pages) {
    if (pages.isEmpty) {
      return const CleanedPagesResult(
        pages: <ExtractedPage>[],
        removedBoilerplateLines: <String>{},
        removedRepeatedWatermark: false,
      );
    }

    final List<List<String>> splitPages = <List<String>>[];
    final Map<String, int> keyPageFrequency = <String, int>{};
    final Map<String, Map<String, int>> keyDisplayCounts =
        <String, Map<String, int>>{};
    final bool detectRepeatedBoilerplate =
        pages.length >= _minPagesForBoilerplateDetection;

    for (final ExtractedPage page in pages) {
      final List<String> lines = _splitNormalizedRawLines(page.rawText);
      splitPages.add(lines);

      if (!detectRepeatedBoilerplate) continue;

      final Set<String> seenKeysOnPage = <String>{};
      for (final String line in lines) {
        final String display = _normalizeLineDisplay(line);
        if (display.isEmpty) continue;
        final String key = _normalizeBoilerplateKey(display);
        if (key.isEmpty) continue;

        final Map<String, int> displayMap = keyDisplayCounts.putIfAbsent(
          key,
          () => <String, int>{},
        );
        displayMap[display] = (displayMap[display] ?? 0) + 1;

        if (seenKeysOnPage.add(key)) {
          keyPageFrequency[key] = (keyPageFrequency[key] ?? 0) + 1;
        }
      }
    }

    final int totalPages = pages.length;
    final Set<String> boilerplateKeys = <String>{};
    final Set<String> boilerplateDisplayLines = <String>{};

    if (detectRepeatedBoilerplate) {
      for (final MapEntry<String, int> entry in keyPageFrequency.entries) {
        final int count = entry.value;
        if (count >= _minBoilerplatePageFrequency &&
            (count / totalPages) >= _boilerplatePageRatioThreshold) {
          boilerplateKeys.add(entry.key);
          boilerplateDisplayLines.add(
            _selectCanonicalDisplay(keyDisplayCounts[entry.key]!, entry.key),
          );
        }
      }
    }

    int removedLineCount = 0;
    final List<ExtractedPage> cleanedPages = <ExtractedPage>[];

    for (int i = 0; i < pages.length; i++) {
      final ExtractedPage original = pages[i];
      final List<String> lines = splitPages[i];
      final List<String> keptLines = <String>[];

      // 1. Strip repeated boilerplate (and explicit page-number labels on multi-page docs).
      for (final String line in lines) {
        final String trimmed = line.replaceAll(_multiSpace, ' ').trim();
        if (trimmed.isEmpty) {
          keptLines.add('');
          continue;
        }

        final String display = trimmed.toLowerCase();
        final String key = _normalizeBoilerplateKey(display);

        if (boilerplateKeys.contains(key)) {
          removedLineCount++;
          continue;
        }
        if (detectRepeatedBoilerplate &&
            _isExplicitPageNumberLine(trimmed)) {
          removedLineCount++;
          continue;
        }
        keptLines.add(trimmed);
      }

      // 2. Iteratively strip standalone Roman/Arabic page numbers at top and
      //    bottom margins (catches page numbers exposed after watermark removal).
      removedLineCount += _stripMarginPageNumbers(keptLines);

      // 3. Strip attached leading page-number prefix on the first non-empty line
      //    (e.g. `V “Kita harus kembali,” Gared mendesak...`).
      _stripLeadingPagePrefixFromFirstLine(
        keptLines,
        pageNumber: original.pageNumber,
      );

      cleanedPages.add(
        ExtractedPage(
          pageNumber: original.pageNumber,
          rawText: keptLines.join('\n'),
        ),
      );
    }

    return CleanedPagesResult(
      pages: List<ExtractedPage>.unmodifiable(cleanedPages),
      removedBoilerplateLines: Set<String>.unmodifiable(
        boilerplateDisplayLines,
      ),
      removedRepeatedWatermark: boilerplateKeys.isNotEmpty,
      removedLineCount: removedLineCount,
    );
  }

  static String _selectCanonicalDisplay(
    Map<String, int> displayCounts,
    String fallback,
  ) {
    String best = fallback;
    int bestCount = -1;
    for (final MapEntry<String, int> entry in displayCounts.entries) {
      if (entry.value > bestCount) {
        bestCount = entry.value;
        best = entry.key;
      }
    }
    return best;
  }

  static List<String> _splitNormalizedRawLines(String raw) {
    if (raw.isEmpty) return const <String>[];
    final String cleaned = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(_invisibleNoise, '')
        .replaceAll(_unicodeHorizontalSpaces, ' ');
    return cleaned.split('\n');
  }

  static String _normalizeLineDisplay(String line) =>
      line.replaceAll(_multiSpace, ' ').trim().toLowerCase();

  /// OCR-resilient comparison key: collapses punctuation and whitespace so
  /// `"tidak untuk diperjual belikan."` matches `"tidak untuk diperjualbelikan"`.
  static String _normalizeBoilerplateKey(String lowerTrimmedLine) {
    final String alnum = lowerTrimmedLine.replaceAll(_nonAlnum, '');
    if (alnum.length >= 4) {
      return alnum;
    }
    return lowerTrimmedLine;
  }

  static bool _isExplicitPageNumberLine(String trimmedLine) {
    if (!_explicitPageNumberPattern.hasMatch(trimmedLine)) return false;
    // Reject empty Roman-wrapper match like `---` or `--`.
    return RegExp(r'[0-9clxvi]', caseSensitive: false).hasMatch(trimmedLine);
  }

  static bool _isStandaloneMarginPageNumber(String trimmedLine) {
    if (trimmedLine.isEmpty) return false;
    if (_bareArabicPageNumberPattern.hasMatch(trimmedLine)) return true;
    if (_isExplicitPageNumberLine(trimmedLine)) return true;
    if (_romanNumeral1To199Pattern.hasMatch(trimmedLine)) return true;
    return false;
  }

  /// Iteratively strips standalone Arabic/Roman page-number lines from the
  /// top and bottom margins of [lines]. Returns count of removed lines.
  static int _stripMarginPageNumbers(List<String> lines) {
    int removed = 0;

    // Trim empty margins and strip top margin page numbers.
    int top = 0;
    while (top < lines.length) {
      final String trimmed = lines[top].trim();
      if (trimmed.isEmpty) {
        top++;
        continue;
      }
      if (_isStandaloneMarginPageNumber(trimmed)) {
        lines[top] = '';
        removed++;
        top++;
        continue;
      }
      break;
    }

    // Strip bottom margin page numbers.
    int bottom = lines.length - 1;
    while (bottom >= top) {
      final String trimmed = lines[bottom].trim();
      if (trimmed.isEmpty) {
        bottom--;
        continue;
      }
      if (_isStandaloneMarginPageNumber(trimmed)) {
        lines[bottom] = '';
        removed++;
        bottom--;
        continue;
      }
      break;
    }

    return removed;
  }

  static void _stripLeadingPagePrefixFromFirstLine(
    List<String> lines, {
    required int pageNumber,
  }) {
    for (int i = 0; i < lines.length; i++) {
      final String trimmed = lines[i].trim();
      if (trimmed.isEmpty) continue;
      lines[i] = stripAttachedLeadingPagePrefix(
        trimmed,
        pageNumber: pageNumber,
      );
      return;
    }
  }

  /// Strips an attached leading page-number prefix merged by PDFium/OCR onto
  /// the first line of a page (e.g. `V “Kita harus kembali,”` -> `“Kita harus kembali,”`),
  /// while preserving legitimate English `"I ..."` sentences, headings, and counts.
  static String stripAttachedLeadingPagePrefix(
    String line, {
    int? pageNumber,
  }) {
    final RegExpMatch? match = _leadingTokenPattern.firstMatch(line);
    if (match == null) return line;

    final String token = match.group(1)!;
    final String rest = match.group(2)!.trimLeft();
    if (rest.isEmpty) return line;

    final bool restStartsWithQuote = _openingQuotePattern.hasMatch(rest);
    final bool restStartsWithCapOrQuote =
        restStartsWithQuote || _uppercaseStartPattern.hasMatch(rest);

    final int? romanValue = _parseRomanNumeral1To199(token);
    if (romanValue != null) {
      if (token.toLowerCase() == 'i') {
        // Never strip English pronoun "I" in normal prose; only strip when
        // immediately followed by an opening dialogue quote (`I “...”`).
        return restStartsWithQuote ? rest : line;
      }
      final bool isAllUpper = token == token.toUpperCase();
      if (restStartsWithQuote ||
          (restStartsWithCapOrQuote &&
              (isAllUpper ||
                  token.length >= 2 ||
                  (pageNumber != null && romanValue == pageNumber)))) {
        return rest;
      }
      return line;
    }

    final int? arabicValue = int.tryParse(token);
    if (arabicValue != null) {
      // Never strip if the line looks like a gloss/footnote itself.
      if (_footnoteGlossCuePattern.hasMatch(line)) return line;
      if (restStartsWithQuote) {
        return rest;
      }
      if (pageNumber != null &&
          arabicValue == pageNumber &&
          _uppercaseStartPattern.hasMatch(rest)) {
        return rest;
      }
    }

    return line;
  }

  static int? _parseRomanNumeral1To199(String token) {
    if (!_romanNumeral1To199Pattern.hasMatch(token)) return null;
    final String upper = token.toUpperCase();
    const Map<String, int> values = <String, int>{
      'I': 1,
      'V': 5,
      'X': 10,
      'L': 50,
      'C': 100,
    };
    int total = 0;
    for (int i = 0; i < upper.length; i++) {
      final int current = values[upper[i]]!;
      final int next = i + 1 < upper.length ? values[upper[i + 1]]! : 0;
      if (current < next) {
        total -= current;
      } else {
        total += current;
      }
    }
    return total > 0 && total <= 199 ? total : null;
  }

  static String _superscriptToDigits(String superscript) {
    const Map<String, String> map = <String, String>{
      '⁰': '0',
      '¹': '1',
      '²': '2',
      '³': '3',
      '⁴': '4',
      '⁵': '5',
      '⁶': '6',
      '⁷': '7',
      '⁸': '8',
      '⁹': '9',
    };
    final StringBuffer sb = StringBuffer();
    for (int i = 0; i < superscript.length; i++) {
      sb.write(map[superscript[i]] ?? superscript[i]);
    }
    return sb.toString();
  }

  /// Splits a cleaned page's raw text into body text and bottom-of-page footer
  /// footnotes (e.g. `¹ Sudah makan? (Bahasa Sunda)`, `* ...`, `[1] ...`,
  /// or OCR-flattened `1 Sudah makan? (Bahasa Sunda)`).
  static _PageFootnoteSplit _splitBodyAndFootnotes(String rawPageText) {
    final List<String> rawLines = _splitNormalizedRawLines(rawPageText)
        .map((String l) => l.replaceAll(_multiSpace, ' ').trim())
        .toList();

    // Trim leading/trailing blank lines.
    int firstNonEmpty = rawLines.indexWhere((String l) => l.isNotEmpty);
    if (firstNonEmpty == -1) {
      return const _PageFootnoteSplit(bodyText: '', footnotes: <String>[]);
    }
    int lastNonEmpty = rawLines.lastIndexWhere((String l) => l.isNotEmpty);
    final List<String> lines = rawLines.sublist(firstNonEmpty, lastNonEmpty + 1);

    final int nonEmptyCount = lines.where((String l) => l.isNotEmpty).length;
    if (nonEmptyCount < 2) {
      return _PageFootnoteSplit(
        bodyText: lines.join('\n'),
        footnotes: const <String>[],
      );
    }

    // Walk upward from the bottom margin to extract contiguous footer footnotes.
    final List<String> extractedReversed = <String>[];
    final List<String> pendingContinuationsReversed = <String>[];
    int? lastConfirmedFootnoteNumber;
    int bodyEndExclusive = lines.length;
    bool sawBlankSinceLastConfirmed = false;

    bool hasBodyContentAbove(int lineIndex) {
      for (int j = 0; j < lineIndex; j++) {
        final String candidate = lines[j];
        if (candidate.isNotEmpty && !_footnoteDividerPattern.hasMatch(candidate)) {
          return true;
        }
      }
      return false;
    }

    Set<String> extractBodyNumericRefs(int exclusiveEnd) {
      final String bodyText = lines.sublist(0, exclusiveEnd).join('\n');
      final Set<String> refs = <String>{};
      for (final RegExpMatch m in _bodySuperscriptRefPattern.allMatches(bodyText)) {
        refs.add(_superscriptToDigits(m.group(0)!));
      }
      for (final RegExpMatch m in _bodyBracketRefPattern.allMatches(bodyText)) {
        refs.add(m.group(1)!);
      }
      for (final RegExpMatch m in _bodyAttachedDigitRefPattern.allMatches(bodyText)) {
        refs.add(m.group(1)!);
      }
      return refs;
    }

    bool hasHorizontalDividerDirectlyAbove(int lineIndex) {
      int j = lineIndex - 1;
      while (j >= 0 && lines[j].isEmpty) {
        j--;
      }
      return j >= 0 && _footnoteDividerPattern.hasMatch(lines[j]);
    }

    for (int idx = lines.length - 1; idx >= 1; idx--) {
      final String line = lines[idx];

      if (line.isEmpty) {
        if (pendingContinuationsReversed.isNotEmpty) {
          // Hit a paragraph break without seeing a footnote start for the trailing lines.
          break;
        }
        sawBlankSinceLastConfirmed = true;
        continue;
      }

      if (_footnoteDividerPattern.hasMatch(line)) {
        if (extractedReversed.isNotEmpty && pendingContinuationsReversed.isEmpty) {
          // Consume the footnote rule divider separating body from footnotes.
          bodyEndExclusive = idx;
        }
        break;
      }

      if (!hasBodyContentAbove(idx)) {
        break;
      }

      final String combinedCandidate = pendingContinuationsReversed.isEmpty
          ? line
          : '$line ${pendingContinuationsReversed.reversed.join(' ')}';

      final _FootnoteMatch? match = _matchFootnoteStart(
        line: line,
        combinedText: combinedCandidate,
        hasDividerAbove: hasHorizontalDividerDirectlyAbove(idx),
        bodyNumericRefs: extractBodyNumericRefs(idx),
        nextConfirmedFootnoteNumber: lastConfirmedFootnoteNumber,
      );

      if (match != null) {
        extractedReversed.add(combinedCandidate.replaceAll(_multiSpace, ' ').trim());
        pendingContinuationsReversed.clear();
        lastConfirmedFootnoteNumber = match.number ?? lastConfirmedFootnoteNumber;
        bodyEndExclusive = idx;
        sawBlankSinceLastConfirmed = false;
        continue;
      }

      // If we already extracted footnotes and crossed a blank line into body text,
      // stop scanning so we never swallow body prose above the footer.
      if (extractedReversed.isNotEmpty && sawBlankSinceLastConfirmed) {
        break;
      }

      // Dialogue lines are body prose, never footnote continuation lines.
      if (_openingQuotePattern.hasMatch(line)) {
        break;
      }

      // Buffer potential wrapped continuation lines (max 4) for a footnote start
      // immediately above this line.
      if (pendingContinuationsReversed.length >= _maxFootnoteContinuationLines) {
        break;
      }
      pendingContinuationsReversed.add(line);
    }

    if (extractedReversed.isEmpty) {
      return _PageFootnoteSplit(
        bodyText: lines.join('\n'),
        footnotes: const <String>[],
      );
    }

    // Trim trailing blank/divider lines from the remaining body text.
    int trimmedBodyEnd = bodyEndExclusive;
    while (trimmedBodyEnd > 0 &&
        (lines[trimmedBodyEnd - 1].isEmpty ||
            _footnoteDividerPattern.hasMatch(lines[trimmedBodyEnd - 1]))) {
      trimmedBodyEnd--;
    }

    return _PageFootnoteSplit(
      bodyText: lines.sublist(0, trimmedBodyEnd).join('\n'),
      footnotes: extractedReversed.reversed.toList(growable: false),
    );
  }

  static _FootnoteMatch? _matchFootnoteStart({
    required String line,
    required String combinedText,
    required bool hasDividerAbove,
    required Set<String> bodyNumericRefs,
    required int? nextConfirmedFootnoteNumber,
  }) {
    final RegExpMatch? superMatch = _superscriptFootnoteStart.firstMatch(line);
    if (superMatch != null) {
      return _FootnoteMatch(
        number: int.tryParse(_superscriptToDigits(superMatch.group(1)!)),
      );
    }

    if (_symbolFootnoteStart.hasMatch(line)) {
      return const _FootnoteMatch();
    }

    final RegExpMatch? bracketMatch = _bracketedFootnoteStart.firstMatch(line);
    if (bracketMatch != null) {
      return _FootnoteMatch(number: int.tryParse(bracketMatch.group(1)!));
    }

    final RegExpMatch? numberedMatch = _numberedFootnoteStart.firstMatch(line);
    if (numberedMatch != null) {
      final String numStr = numberedMatch.group(1)!;
      final int? number = int.tryParse(numStr);
      final bool hasGlossCue = _footnoteGlossCuePattern.hasMatch(combinedText);
      final bool matchesBodyRef = bodyNumericRefs.contains(numStr);
      final bool precedesNextFootnote =
          number != null &&
          nextConfirmedFootnoteNumber != null &&
          number == nextConfirmedFootnoteNumber - 1;

      if (hasGlossCue ||
          matchesBodyRef ||
          hasDividerAbove ||
          precedesNextFootnote) {
        return _FootnoteMatch(number: number);
      }
    }

    return null;
  }

  /// Segments a list of extracted PDF pages into ordered [TextSegment]s.
  /// Repeated headers/footers/watermarks, margin Roman/Arabic page numbers,
  /// and attached leading page prefixes are stripped automatically when
  /// [stripBoilerplate] is `true` (default).
  /// Footer footnotes are separated and emitted as [SegmentType.footnote]
  /// segments after each page's body segments when [detectFootnotes] is `true`.
  List<TextSegment> segmentPages({
    required String bookId,
    required List<ExtractedPage> pages,
    DateTime? createdAt,
    bool stripBoilerplate = true,
    bool detectFootnotes = true,
    int startingSequenceNo = 0,
  }) {
    final List<ExtractedPage> effectivePages = stripBoilerplate
        ? cleanPages(pages).pages
        : pages;
    final DateTime timestamp = (createdAt ?? _clock()).toUtc();
    final List<TextSegment> results = <TextSegment>[];
    int sequenceNo = startingSequenceNo;

    for (final ExtractedPage page in effectivePages) {
      final _PageFootnoteSplit split = detectFootnotes
          ? _splitBodyAndFootnotes(page.rawText)
          : _PageFootnoteSplit(
              bodyText: page.rawText,
              footnotes: const <String>[],
            );

      final String normalizedBody = normalizeWhitespace(split.bodyText);
      int nextParagraphIndex = 0;

      if (normalizedBody.isNotEmpty) {
        final List<String> paragraphs = normalizedBody.split('\n\n');
        int pageCursor = 0;

        for (int pIndex = 0; pIndex < paragraphs.length; pIndex++) {
          final String paragraph = paragraphs[pIndex];
          final int paragraphStart = normalizedBody.indexOf(
            paragraph,
            pageCursor,
          );
          final int safeParagraphStart = paragraphStart >= 0
              ? paragraphStart
              : pageCursor;
          pageCursor = safeParagraphStart + paragraph.length;

          final List<_ChunkSpan> chunks = _chunkParagraph(paragraph);
          for (final _ChunkSpan chunk in chunks) {
            final String content = chunk.text.trim();
            if (content.isEmpty) continue;

            results.add(
              TextSegment(
                id: _idGenerator(),
                bookId: bookId,
                sequenceNo: sequenceNo,
                pageNumber: page.pageNumber,
                paragraphIndex: pIndex,
                content: content,
                charCount: content.length,
                startOffset: safeParagraphStart + chunk.startOffset,
                endOffset: safeParagraphStart + chunk.endOffset,
                segmentType: SegmentType.body,
                createdAt: timestamp,
              ),
            );
            sequenceNo++;
          }
        }
        nextParagraphIndex = paragraphs.length;
      }

      for (final String rawFootnote in split.footnotes) {
        final String normalizedFootnote = normalizeWhitespace(rawFootnote);
        if (normalizedFootnote.isEmpty) continue;

        final List<_ChunkSpan> chunks = _chunkParagraph(normalizedFootnote);
        for (final _ChunkSpan chunk in chunks) {
          final String content = chunk.text.trim();
          if (content.isEmpty) continue;

          results.add(
            TextSegment(
              id: _idGenerator(),
              bookId: bookId,
              sequenceNo: sequenceNo,
              pageNumber: page.pageNumber,
              paragraphIndex: nextParagraphIndex,
              content: content,
              charCount: content.length,
              startOffset: chunk.startOffset,
              endOffset: chunk.endOffset,
              segmentType: SegmentType.footnote,
              createdAt: timestamp,
            ),
          );
          sequenceNo++;
        }
        nextParagraphIndex++;
      }
    }

    return results;
  }

  /// Convenience wrapper for segmenting a single text block or page.
  List<TextSegment> segmentText({
    required String bookId,
    required String rawText,
    int? pageNumber,
    DateTime? createdAt,
    bool detectFootnotes = true,
  }) {
    final _PageFootnoteSplit split = detectFootnotes
        ? _splitBodyAndFootnotes(rawText)
        : _PageFootnoteSplit(bodyText: rawText, footnotes: const <String>[]);

    final String normalizedBody = normalizeWhitespace(split.bodyText);
    if (normalizedBody.isEmpty && split.footnotes.isEmpty) {
      return const <TextSegment>[];
    }

    final DateTime timestamp = (createdAt ?? _clock()).toUtc();
    final List<TextSegment> results = <TextSegment>[];
    int sequenceNo = 0;
    int nextParagraphIndex = 0;

    if (normalizedBody.isNotEmpty) {
      final List<String> paragraphs = normalizedBody.split('\n\n');
      int cursor = 0;

      for (int pIndex = 0; pIndex < paragraphs.length; pIndex++) {
        final String paragraph = paragraphs[pIndex];
        final int paragraphStart = normalizedBody.indexOf(paragraph, cursor);
        final int safeParagraphStart = paragraphStart >= 0
            ? paragraphStart
            : cursor;
        cursor = safeParagraphStart + paragraph.length;

        final List<_ChunkSpan> chunks = _chunkParagraph(paragraph);
        for (final _ChunkSpan chunk in chunks) {
          final String content = chunk.text.trim();
          if (content.isEmpty) continue;

          results.add(
            TextSegment(
              id: _idGenerator(),
              bookId: bookId,
              sequenceNo: sequenceNo,
              pageNumber: pageNumber,
              paragraphIndex: pIndex,
              content: content,
              charCount: content.length,
              startOffset: safeParagraphStart + chunk.startOffset,
              endOffset: safeParagraphStart + chunk.endOffset,
              segmentType: SegmentType.body,
              createdAt: timestamp,
            ),
          );
          sequenceNo++;
        }
      }
      nextParagraphIndex = paragraphs.length;
    }

    for (final String rawFootnote in split.footnotes) {
      final String normalizedFootnote = normalizeWhitespace(rawFootnote);
      if (normalizedFootnote.isEmpty) continue;

      final List<_ChunkSpan> chunks = _chunkParagraph(normalizedFootnote);
      for (final _ChunkSpan chunk in chunks) {
        final String content = chunk.text.trim();
        if (content.isEmpty) continue;

        results.add(
          TextSegment(
            id: _idGenerator(),
            bookId: bookId,
            sequenceNo: sequenceNo,
            pageNumber: pageNumber,
            paragraphIndex: nextParagraphIndex,
            content: content,
            charCount: content.length,
            startOffset: chunk.startOffset,
            endOffset: chunk.endOffset,
            segmentType: SegmentType.footnote,
            createdAt: timestamp,
          ),
        );
        sequenceNo++;
      }
      nextParagraphIndex++;
    }

    return results;
  }

  List<_ChunkSpan> _chunkParagraph(String paragraph) {
    if (paragraph.length <= targetMaxChars) {
      return <_ChunkSpan>[
        _ChunkSpan(text: paragraph, startOffset: 0, endOffset: paragraph.length),
      ];
    }

    final List<_ChunkSpan> rawSentences = _splitIntoSentences(paragraph);
    final List<_ChunkSpan> units = <_ChunkSpan>[];
    for (final _ChunkSpan sentence in rawSentences) {
      if (sentence.text.length <= hardMaxChars) {
        units.add(sentence);
      } else {
        units.addAll(_splitOversizedSpan(sentence));
      }
    }

    final List<_ChunkSpan> chunks = <_ChunkSpan>[];
    _ChunkSpan? active;

    for (final _ChunkSpan unit in units) {
      if (active == null) {
        active = unit;
        continue;
      }

      final int combinedLength = unit.endOffset - active.startOffset;
      if (combinedLength <= targetMaxChars) {
        active = _ChunkSpan(
          text: paragraph.substring(active.startOffset, unit.endOffset).trim(),
          startOffset: active.startOffset,
          endOffset: unit.endOffset,
        );
      } else {
        chunks.add(active);
        active = unit;
      }
    }

    if (active != null) {
      chunks.add(active);
    }

    // Avoid a tiny orphan trailing chunk when it safely fits under hardMaxChars.
    if (chunks.length >= 2) {
      final _ChunkSpan last = chunks.last;
      final _ChunkSpan prev = chunks[chunks.length - 2];
      final int mergedLength = last.endOffset - prev.startOffset;
      if (last.text.length < targetMinChars && mergedLength <= hardMaxChars) {
        chunks.removeLast();
        chunks[chunks.length - 1] = _ChunkSpan(
          text: paragraph.substring(prev.startOffset, last.endOffset).trim(),
          startOffset: prev.startOffset,
          endOffset: last.endOffset,
        );
      }
    }

    return chunks;
  }

  List<_ChunkSpan> _splitIntoSentences(String text) {
    final List<_ChunkSpan> sentences = <_ChunkSpan>[];
    int start = 0;
    int i = 0;
    bool inStraightDoubleQuote = false;
    int curlyDoubleQuoteDepth = 0;

    while (i < text.length) {
      final String ch = text[i];

      if (ch == '"') {
        inStraightDoubleQuote = !inStraightDoubleQuote;
      } else if (ch == '“' || ch == '«') {
        curlyDoubleQuoteDepth++;
      } else if (ch == '”' || ch == '»') {
        if (curlyDoubleQuoteDepth > 0) curlyDoubleQuoteDepth--;
      }

      if (ch == '.' || ch == '!' || ch == '?' || ch == '…') {
        int end = i + 1;
        // Consume repeated punctuation (e.g. "?!", "...")
        while (end < text.length &&
            (text[end] == '.' ||
                text[end] == '!' ||
                text[end] == '?' ||
                text[end] == '…')) {
          end++;
        }

        // Consume any immediately following closing quotes or brackets.
        while (end < text.length && _isClosingWrapper(text[end])) {
          final String closeCh = text[end];
          if (closeCh == '"') {
            inStraightDoubleQuote = !inStraightDoubleQuote;
          } else if (closeCh == '”' || closeCh == '»') {
            if (curlyDoubleQuoteDepth > 0) curlyDoubleQuoteDepth--;
          }
          end++;
        }

        final bool atEnd = end >= text.length;
        final bool followedBySpace = !atEnd && text[end] == ' ';

        if (atEnd || followedBySpace) {
          final String candidate = text.substring(start, end).trim();
          final int nextWordIdx = _skipSpaces(text, end);
          final String remainder = nextWordIdx < text.length
              ? text.substring(nextWordIdx)
              : '';

          final bool insideQuote =
              inStraightDoubleQuote || curlyDoubleQuoteDepth > 0;
          final bool isAbbrev = _endsWithAbbreviation(candidate);
          final bool startsNewSentence =
              atEnd || _sentenceStartCharPattern.hasMatch(remainder);

          // Keep dialogue + attribution (e.g. `"Wait!" she whispered.`) unified,
          // and avoid breaking short multi-sentence quotes prematurely unless
          // the quote itself grows past targetMaxChars.
          final bool allowBreakInsideQuote =
              !insideQuote || candidate.length >= targetMaxChars;

          if (!isAbbrev && startsNewSentence && allowBreakInsideQuote) {
            final int trimmedStart = _skipSpaces(text, start);
            final int trimmedEnd = _trimRightIndex(text, trimmedStart, end);
            if (trimmedEnd > trimmedStart) {
              sentences.add(
                _ChunkSpan(
                  text: text.substring(trimmedStart, trimmedEnd),
                  startOffset: trimmedStart,
                  endOffset: trimmedEnd,
                ),
              );
            }
            start = nextWordIdx;
            i = nextWordIdx;
            continue;
          }
        }
        i = end;
        continue;
      }

      i++;
    }

    if (start < text.length) {
      final int trimmedStart = _skipSpaces(text, start);
      final int trimmedEnd = _trimRightIndex(text, trimmedStart, text.length);
      if (trimmedEnd > trimmedStart) {
        sentences.add(
          _ChunkSpan(
            text: text.substring(trimmedStart, trimmedEnd),
            startOffset: trimmedStart,
            endOffset: trimmedEnd,
          ),
        );
      }
    }

    return sentences;
  }

  List<_ChunkSpan> _splitOversizedSpan(_ChunkSpan span) {
    final List<_ChunkSpan> pieces = <_ChunkSpan>[];
    final String text = span.text;
    int offset = 0;

    while (offset < text.length) {
      final int remaining = text.length - offset;
      if (remaining <= hardMaxChars) {
        final int trimStart = _skipSpaces(text, offset);
        final int trimEnd = _trimRightIndex(text, trimStart, text.length);
        if (trimEnd > trimStart) {
          pieces.add(
            _ChunkSpan(
              text: text.substring(trimStart, trimEnd),
              startOffset: span.startOffset + trimStart,
              endOffset: span.startOffset + trimEnd,
            ),
          );
        }
        break;
      }

      final int preferredLimit = offset + targetMaxChars < text.length
          ? offset + targetMaxChars
          : text.length;
      final int hardLimit = offset + hardMaxChars < text.length
          ? offset + hardMaxChars
          : text.length;

      // Prefer a clause boundary near targetMaxChars, then anywhere up to hardMaxChars,
      // then a word boundary, and finally a hard character cut.
      int cut = _findBestBreakPoint(
        text,
        minIndex: offset + targetMinChars,
        maxIndex: preferredLimit,
        clauseOnly: true,
      );
      if (cut == -1) {
        cut = _findBestBreakPoint(
          text,
          minIndex: offset + targetMinChars,
          maxIndex: hardLimit,
          clauseOnly: true,
        );
      }
      if (cut == -1) {
        cut = _findBestBreakPoint(
          text,
          minIndex: offset + targetMinChars,
          maxIndex: preferredLimit,
          clauseOnly: false,
        );
      }
      if (cut == -1) {
        cut = _findBestBreakPoint(
          text,
          minIndex: offset + 1,
          maxIndex: hardLimit,
          clauseOnly: false,
        );
      }
      if (cut == -1 || cut <= offset) {
        cut = hardLimit;
      }

      final int trimStart = _skipSpaces(text, offset);
      final int trimEnd = _trimRightIndex(text, trimStart, cut);
      if (trimEnd > trimStart) {
        pieces.add(
          _ChunkSpan(
            text: text.substring(trimStart, trimEnd),
            startOffset: span.startOffset + trimStart,
            endOffset: span.startOffset + trimEnd,
          ),
        );
      }
      offset = _skipSpaces(text, cut);
    }

    return pieces;
  }

  int _findBestBreakPoint(
    String text, {
    required int minIndex,
    required int maxIndex,
    required bool clauseOnly,
  }) {
    final int safeMin = minIndex.clamp(0, text.length);
    final int safeMax = maxIndex.clamp(safeMin, text.length);

    for (int i = safeMax - 1; i >= safeMin; i--) {
      final String ch = text[i];
      if (clauseOnly) {
        if ((ch == ';' || ch == ':' || ch == ',' || ch == '—' || ch == '–') &&
            (i + 1 >= text.length || text[i + 1] == ' ')) {
          return i + 1;
        }
      } else if (ch == ' ') {
        return i;
      }
    }
    return -1;
  }

  bool _isClosingWrapper(String ch) =>
      ch == '"' ||
      ch == '”' ||
      ch == '»' ||
      ch == "'" ||
      ch == '’' ||
      ch == ')' ||
      ch == ']';

  bool _endsWithAbbreviation(String candidate) {
    final int lastSpace = candidate.lastIndexOf(' ');
    final String lastWord = (lastSpace >= 0
            ? candidate.substring(lastSpace + 1)
            : candidate)
        .toLowerCase();
    return _commonAbbreviations.contains(lastWord);
  }

  int _skipSpaces(String text, int index) {
    int i = index;
    while (i < text.length && text[i] == ' ') {
      i++;
    }
    return i;
  }

  int _trimRightIndex(String text, int start, int end) {
    int i = end;
    while (i > start && text[i - 1] == ' ') {
      i--;
    }
    return i;
  }
}

class _PageFootnoteSplit {
  const _PageFootnoteSplit({
    required this.bodyText,
    required this.footnotes,
  });

  final String bodyText;
  final List<String> footnotes;
}

class _FootnoteMatch {
  const _FootnoteMatch({this.number});

  final int? number;
}

class _ChunkSpan {
  const _ChunkSpan({
    required this.text,
    required this.startOffset,
    required this.endOffset,
  });

  final String text;
  final int startOffset;
  final int endOffset;
}
