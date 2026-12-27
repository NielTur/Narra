/// Detected primary language of a book's text for TTS voice/locale selection.
enum BookLanguage {
  indonesian('id-ID'),
  english('en-US');

  const BookLanguage(this.bcp47Locale);

  final String bcp47Locale;
}

/// Lightweight, 100% offline heuristic language detector distinguishing
/// Indonesian and English book prose/dialogue without any external dependency.
abstract final class LanguageDetector {
  static final RegExp _tokenPattern = RegExp(r"[A-Za-zÀ-ÖØ-öø-ÿ]+(?:'[A-Za-z]+)?");

  static const Set<String> _indonesianFunctionWords = <String>{
    'yang',
    'tidak',
    'tak',
    'dengan',
    'dari',
    'untuk',
    'sudah',
    'adalah',
    'aku',
    'dia',
    'mereka',
    'saya',
    'itu',
    'ini',
    'dan',
    'di',
    'ke',
    'pada',
    'akan',
    'bisa',
    'juga',
    'dalam',
    'karena',
    'atau',
    'tapi',
    'tetapi',
    'kita',
    'kami',
    'kamu',
    'kau',
    'ia',
    'lagi',
    'masih',
    'hanya',
    'saja',
    'bahwa',
    'seperti',
    'oleh',
    'ketika',
    'saat',
    'sambil',
    'lalu',
    'kemudian',
    'kalau',
    'jika',
    'belum',
    'pernah',
    'semua',
    'harus',
    'sangat',
    'lebih',
    'telah',
    'pun',
    'agar',
    'sampai',
    'hingga',
    'sedang',
    'seseorang',
    'kata',
    'katanya',
    'ucap',
    'ucapnya',
    'tanya',
    'tanyanya',
    'jawab',
    'jawabnya',
    'bisik',
    'bisiknya',
    'gumam',
    'gumamnya',
    'mendesak',
    'terlihat',
    'sekitar',
    'mulai',
    'kembali',
  };

  static const Set<String> _englishFunctionWords = <String>{
    'the',
    'and',
    'that',
    'with',
    'from',
    'they',
    'have',
    'this',
    'were',
    'said',
    'would',
    'she',
    'his',
    'her',
    'not',
    'was',
    'for',
    'you',
    'are',
    'but',
    'had',
    'what',
    'when',
    'who',
    'will',
    'there',
    'their',
    'been',
    'into',
    'could',
    'should',
    'them',
    'then',
    'him',
    'my',
    'your',
    'our',
    'its',
    'out',
    'about',
    'just',
    'which',
    'where',
    'while',
    'before',
    'after',
    'through',
    'around',
    'because',
    'again',
    'never',
    'still',
    'only',
    'asked',
    'replied',
    'whispered',
    'muttered',
    'urged',
    'back',
    'dark',
    'night',
  };

  static const Set<String> _englishContractions = <String>{
    "don't",
    "didn't",
    "won't",
    "can't",
    "isn't",
    "wasn't",
    "weren't",
    "haven't",
    "hasn't",
    "hadn't",
    "couldn't",
    "wouldn't",
    "shouldn't",
    "i'm",
    "i've",
    "i'll",
    "i'd",
    "he's",
    "she's",
    "it's",
    "they're",
    "we're",
    "you're",
    "that's",
    "there's",
    "let's",
  };

  /// Classifies [sampleText] as [BookLanguage.indonesian] or [BookLanguage.english].
  /// Defaults to [BookLanguage.indonesian] on empty input or tied scores.
  static BookLanguage detectFromText(String sampleText) {
    final String trimmed = sampleText.trim();
    if (trimmed.isEmpty) return BookLanguage.indonesian;

    int idScore = 0;
    int enScore = 0;

    for (final RegExpMatch match in _tokenPattern.allMatches(trimmed)) {
      final String token = match.group(0)!.toLowerCase();

      if (_englishContractions.contains(token)) {
        enScore += 2;
        continue;
      }

      if (_indonesianFunctionWords.contains(token)) {
        idScore += 2;
        continue;
      }

      if (_englishFunctionWords.contains(token)) {
        enScore += 2;
        continue;
      }

      // Common Indonesian enclitic suffix `-nya` (e.g. matanya, suaranya, hatinya)
      if (token.length >= 5 && token.endsWith('nya')) {
        idScore += 1;
      } else if (token.length >= 6 &&
          (token.startsWith('meng') ||
              token.startsWith('meny') ||
              token.startsWith('ber') && !token.startsWith('berr'))) {
        // Light boost for distinctive Indonesian verbal prefixes (avoiding EN berry/etc.)
        if (token.startsWith('meng') || token.startsWith('meny')) {
          idScore += 1;
        }
      }
    }

    if (enScore > idScore) {
      return BookLanguage.english;
    }
    return BookLanguage.indonesian;
  }

  /// Detects primary book language from up to [maxSegments] non-empty segment texts.
  static BookLanguage detectFromSegments(
    List<String> segmentTexts, {
    int maxSegments = 8,
  }) {
    if (segmentTexts.isEmpty || maxSegments <= 0) {
      return BookLanguage.indonesian;
    }

    final StringBuffer buffer = StringBuffer();
    int collected = 0;
    for (final String text in segmentTexts) {
      final String trimmed = text.trim();
      if (trimmed.isEmpty) continue;
      if (collected > 0) buffer.write(' ');
      buffer.write(trimmed);
      collected++;
      if (collected >= maxSegments) break;
    }

    return detectFromText(buffer.toString());
  }
}
