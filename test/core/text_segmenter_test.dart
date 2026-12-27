import 'package:flutter_test/flutter_test.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/utils/text_segmenter.dart';
import 'package:narra/features/reader/domain/text_segment.dart';

void main() {
  late TextSegmenter segmenter;
  int idCounter = 0;

  setUp(() {
    idCounter = 0;
    segmenter = TextSegmenter(
      idGenerator: () => 'seg-${++idCounter}',
      clock: () => DateTime.utc(2026, 12, 23, 12, 0),
    );
  });

  group('TextSegmenter.normalizeWhitespace', () {
    test('normalizes line breaks, unicode spaces, and tabs while preserving punctuation and quotes', () {
      const String raw =
          '  “Hello,\u00A0world!”\t\tshe\u200B whispered.\r\n'
          'Soft\u00ADhyphen and   multiple   spaces.\r\n\r\n\r\n'
          'Second   paragraph — with em-dash, ellipses…, and \'single quotes\'!  ';

      final String normalized = TextSegmenter.normalizeWhitespace(raw);

      expect(
        normalized,
        '“Hello, world!” she whispered. Softhyphen and multiple spaces.\n\n'
        'Second paragraph — with em-dash, ellipses…, and \'single quotes\'!',
      );
    });

    test('separates adjacent dialogue lines even when split by a single newline', () {
      const String raw =
          '"Don\'t move," Mara warned.\n'
          '"Why? What did you hear?" Jon whispered back.';

      final String normalized = TextSegmenter.normalizeWhitespace(raw);

      expect(
        normalized,
        '"Don\'t move," Mara warned.\n\n'
        '"Why? What did you hear?" Jon whispered back.',
      );
    });
  });

  group('TextSegmenter.segmentPages', () {
    test('skips blank pages while preserving true page numbers and contiguous sequence numbers', () {
      final List<TextSegment> segments = segmenter.segmentPages(
        bookId: 'book-1',
        pages: const <ExtractedPage>[
          ExtractedPage(pageNumber: 1, rawText: '   \n\t\r\n  '),
          ExtractedPage(
            pageNumber: 2,
            rawText: 'Opening line on page two.\n\nSecond paragraph on page two.',
          ),
          ExtractedPage(pageNumber: 3, rawText: ''),
          ExtractedPage(pageNumber: 4, rawText: 'Chapter continues on page four.'),
        ],
      );

      expect(segments.length, 3);
      expect(segments.map((TextSegment s) => s.sequenceNo), <int>[0, 1, 2]);
      expect(segments.map((TextSegment s) => s.pageNumber), <int?>[2, 2, 4]);
      expect(segments.map((TextSegment s) => s.paragraphIndex), <int>[0, 1, 0]);
      for (final TextSegment seg in segments) {
        expect(seg.charCount, seg.content.length);
        expect(seg.startOffset, isNotNull);
        expect(seg.endOffset, isNotNull);
        expect(seg.endOffset! - seg.startOffset!, seg.content.length);
      }
    });

    test('splits long paragraphs on sentence boundaries within target range and <= 1000 hard cap', () {
      // 12 well-formed sentences (~110 chars each => ~1350 chars total).
      final String longParagraph = List<String>.generate(
        12,
        (int i) =>
            'Sentence number ${i + 1} describes the lantern swaying softly above the rain-slick cobblestones in the silent alley.',
      ).join(' ');

      final List<TextSegment> segments = segmenter.segmentPages(
        bookId: 'book-long',
        pages: <ExtractedPage>[
          ExtractedPage(pageNumber: 5, rawText: longParagraph),
        ],
      );

      expect(segments.length, greaterThanOrEqualTo(3));
      for (final TextSegment seg in segments) {
        expect(seg.content.length, lessThanOrEqualTo(AppLimits.segmentHardMaxChars));
        expect(seg.content.length, greaterThanOrEqualTo(AppLimits.segmentTargetMinChars));
        expect(seg.content.endsWith('.'), isTrue);
        expect(seg.pageNumber, 5);
        expect(seg.paragraphIndex, 0);
      }

      // Rejoined content should preserve every sentence without loss.
      final String rejoined = segments.map((TextSegment s) => s.content).join(' ');
      expect(rejoined, longParagraph);
    });

    test('enforces <= 1000 hard cap even for a single run-on sentence or unbroken token', () {
      final String runOnSentence = List<String>.generate(
        40,
        (int i) => 'clause number $i flowing steadily onward without a period',
      ).join(', ');
      final String giantToken = 'A' * 1600;

      final List<TextSegment> segments = segmenter.segmentPages(
        bookId: 'book-extreme',
        pages: <ExtractedPage>[
          ExtractedPage(
            pageNumber: 1,
            rawText: '$runOnSentence.\n\n$giantToken',
          ),
        ],
      );

      expect(segments.length, greaterThanOrEqualTo(4));
      for (final TextSegment seg in segments) {
        expect(seg.content.length, lessThanOrEqualTo(AppLimits.segmentHardMaxChars));
        expect(seg.content.isNotEmpty, isTrue);
      }
    });

    test('preserves dialogue quotes and speech attributions intact', () {
      const String dialoguePage =
          '"Watch out!" she cried, grabbing his sleeve before the beam fell. '
          '"We have to reach the stairwell before the corridor floods!"\n\n'
          '“Tenang, aku di sini,” bisik Arka sambil menggenggam tangannya.\n'
          '“Jangan lepaskan, ya?” jawabnya pelan.';

      final List<TextSegment> segments = segmenter.segmentPages(
        bookId: 'book-dialogue',
        pages: const <ExtractedPage>[
          ExtractedPage(pageNumber: 7, rawText: dialoguePage),
        ],
      );

      expect(segments.length, 3);
      expect(
        segments[0].content,
        contains('"Watch out!" she cried, grabbing his sleeve'),
      );
      expect(
        segments[1].content,
        '“Tenang, aku di sini,” bisik Arka sambil menggenggam tangannya.',
      );
      expect(segments[2].content, '“Jangan lepaskan, ya?” jawabnya pelan.');
    });

    test('does not split on common English or Indonesian abbreviations', () {
      final String paragraph =
          'Dr. Hendra spoke with Mr. Wijaya on Jl. Merdeka before checking Hlm. 12 of the archive. '
          'Meanwhile Prof. Sari examined the fragile map carefully under the warm desk lamp, noting every contour line along the harbor coast. '
          'By midnight the entire team agreed the route was safe enough to cross before dawn arrived. '
          'They packed their lanterns, locked the wooden cabinets, and stepped quietly into the cool mountain breeze.';

      final List<TextSegment> segments = segmenter.segmentText(
        bookId: 'book-abbr',
        rawText: paragraph,
        pageNumber: 3,
      );

      expect(segments.first.content, startsWith('Dr. Hendra spoke with Mr. Wijaya on Jl. Merdeka before checking Hlm. 12'));
      for (final TextSegment seg in segments) {
        expect(seg.content.length, lessThanOrEqualTo(AppLimits.segmentHardMaxChars));
      }
    });
  });

  group('TextSegmenter.cleanPages (watermark & boilerplate stripping)', () {
    test('strips repeated watermark across 10-page scanned PDF yielding 0 segments', () {
      final List<ExtractedPage> scannedPages = List<ExtractedPage>.generate(
        10,
        (int i) => ExtractedPage(
          pageNumber: i + 1,
          rawText: i.isEven
              ? '  Tidak untuk diperjualbelikan koleksi pribadi  '
              : 'TIDAK   UNTUK DIPERJUALBELIKAN KOLEKSI PRIBADI\n\n${i + 1}',
        ),
      );

      final CleanedPagesResult cleaned = TextSegmenter.cleanPages(scannedPages);
      expect(cleaned.removedRepeatedWatermark, isTrue);
      expect(
        cleaned.removedBoilerplateLines,
        contains('tidak untuk diperjualbelikan koleksi pribadi'),
      );
      expect(cleaned.removedLineCount, greaterThanOrEqualTo(10));

      final List<TextSegment> segments = segmenter.segmentPages(
        bookId: 'book-scanned-watermark',
        pages: scannedPages,
      );
      expect(segments, isEmpty);
    });

    test('strips repeated watermarks and standalone page numbers while keeping story prose and dialogue intact', () {
      const String watermark = 'tidak untuk diperjualbelikan koleksi pribadi';
      final List<ExtractedPage> bookPages = <ExtractedPage>[
        const ExtractedPage(
          pageNumber: 1,
          rawText:
              '$watermark\n'
              'Chapter 1\n\n'
              'The lantern flickered against the harbor mist as Mara stepped onto the pier.\n'
              '1',
        ),
        const ExtractedPage(
          pageNumber: 2,
          rawText:
              '$watermark\n'
              '"Are you sure the ferry still runs tonight?" Jon asked softly.\n\n'
              '"Only if we reach gate 12 before midnight," Mara replied.\n'
              '- 2 -',
        ),
        const ExtractedPage(
          pageNumber: 3,
          rawText:
              '$watermark\n'
              'Bab 2\n\n'
              'Angin malam berembus pelan menyusuri lorong pelabuhan yang sepi.\n'
              '— 3 —',
        ),
        const ExtractedPage(
          pageNumber: 4,
          rawText:
              '$watermark\n'
              'She checked her watch twice and counted twelve steps to the iron door.\n'
              'Halaman 4',
        ),
        const ExtractedPage(
          pageNumber: 5,
          rawText:
              '$watermark\n'
              'Behind the glass, a warm amber lamp glowed beside stacked manuscripts.\n'
              'Page 5 of 6',
        ),
        const ExtractedPage(
          pageNumber: 6,
          rawText:
              'Tidak  Untuk  Diperjualbelikan  Koleksi  Pribadi\n'
              '“Kita sampai tepat waktu,” bisiknya sambil membuka pintu.\n'
              '6 / 6',
        ),
      ];

      final CleanedPagesResult cleaned = TextSegmenter.cleanPages(bookPages);
      expect(cleaned.removedRepeatedWatermark, isTrue);
      expect(cleaned.removedBoilerplateLines, <String>{watermark});

      final List<TextSegment> segments = segmenter.segmentPages(
        bookId: 'book-real-novel',
        pages: bookPages,
      );

      expect(segments.isNotEmpty, isTrue);
      final String combined = segments.map((TextSegment s) => s.content).join('\n');
      expect(combined.toLowerCase(), isNot(contains('diperjualbelikan')));
      expect(combined, isNot(contains('Halaman 4')));
      expect(combined, isNot(contains('Page 5 of 6')));
      expect(combined, isNot(contains('6 / 6')));
      expect(combined, isNot(contains('- 2 -')));
      expect(combined, isNot(contains('— 3 —')));

      // Legitimate story headings, prose, and dialogue must survive intact.
      expect(combined, contains('Chapter 1'));
      expect(combined, contains('Bab 2'));
      expect(combined, contains('The lantern flickered against the harbor mist'));
      expect(combined, contains('"Are you sure the ferry still runs tonight?" Jon asked softly.'));
      expect(combined, contains('"Only if we reach gate 12 before midnight," Mara replied.'));
      expect(combined, contains('Angin malam berembus pelan'));
      expect(combined, contains('“Kita sampai tepat waktu,” bisiknya sambil membuka pintu.'));
    });

    test('preserves lines that appear on fewer than 60% of pages and skips boilerplate detection on <3 pages', () {
      final List<ExtractedPage> twoPages = const <ExtractedPage>[
        ExtractedPage(pageNumber: 1, rawText: 'Repeated refrain\nFirst page story.'),
        ExtractedPage(pageNumber: 2, rawText: 'Repeated refrain\nSecond page story.'),
      ];
      final CleanedPagesResult shortDoc = TextSegmenter.cleanPages(twoPages);
      expect(shortDoc.removedRepeatedWatermark, isFalse);
      expect(shortDoc.removedBoilerplateLines, isEmpty);

      final List<ExtractedPage> fivePages = const <ExtractedPage>[
        ExtractedPage(pageNumber: 1, rawText: 'Rare motif\nPage one prose.'),
        ExtractedPage(pageNumber: 2, rawText: 'Rare motif\nPage two prose.'),
        ExtractedPage(pageNumber: 3, rawText: 'Page three prose.'),
        ExtractedPage(pageNumber: 4, rawText: 'Page four prose.'),
        ExtractedPage(pageNumber: 5, rawText: 'Page five prose.'),
      ];
      final CleanedPagesResult rareLineDoc = TextSegmenter.cleanPages(fivePages);
      expect(rareLineDoc.removedRepeatedWatermark, isFalse);
      expect(rareLineDoc.pages.first.rawText, contains('Rare motif'));
    });

    test('strips OCR-noisy repeated watermarks across pages (spacing & punctuation jitter)', () {
      final List<ExtractedPage> ocrPages = const <ExtractedPage>[
        ExtractedPage(
          pageNumber: 1,
          rawText:
              'tidak untuk diperjualbelikan\n'
              'Hujan turun pelan di kota lama.\n'
              'koleksi pribadi',
        ),
        ExtractedPage(
          pageNumber: 2,
          rawText:
              'Tidak untuk diperjual belikan.\n'
              'Langkah kaki bergema di trotoar basah.\n'
              'Koleksi  pribadi',
        ),
        ExtractedPage(
          pageNumber: 3,
          rawText:
              'TIDAK UNTUK DIPERJUAL-BELIKAN\n'
              'Lampu jalan menyala kekuningan.\n'
              'koleksi, pribadi!',
        ),
        ExtractedPage(
          pageNumber: 4,
          rawText:
              'tidak untuk diperjual  belikan\n'
              'Malam semakin larut dan sunyi.\n'
              'KOLEKSI PRIBADI',
        ),
      ];

      final CleanedPagesResult cleaned = TextSegmenter.cleanPages(ocrPages);
      expect(cleaned.removedRepeatedWatermark, isTrue);
      expect(cleaned.removedBoilerplateLines.length, 2);

      final List<TextSegment> segments = segmenter.segmentPages(
        bookId: 'book-ocr-wm',
        pages: ocrPages,
      );
      expect(segments.length, 4);
      final String combined = segments.map((TextSegment s) => s.content).join('\n');
      expect(combined.toLowerCase(), isNot(contains('diperjual')));
      expect(combined.toLowerCase(), isNot(contains('koleksi')));
      expect(combined, contains('Hujan turun pelan di kota lama.'));
      expect(combined, contains('Malam semakin larut dan sunyi.'));
    });

    test('strips standalone Roman numerals at top/bottom margins while preserving Bab V, Chapter IV, and prose I', () {
      final List<ExtractedPage> pages = const <ExtractedPage>[
        ExtractedPage(
          pageNumber: 4,
          rawText:
              'iv\n'
              'Chapter IV\n\n'
              'I walked quietly across the frozen courtyard.\n'
              'I knew the watchmen were awake.\n'
              '- 4 -',
        ),
        ExtractedPage(
          pageNumber: 5,
          rawText:
              'V\n'
              'Bab V\n\n'
              'Angin utara bertiup menembus pepohonan pinus.\n'
              'xii',
        ),
      ];

      final List<TextSegment> segments = segmenter.segmentPages(
        bookId: 'book-roman',
        pages: pages,
      );

      final List<String> contents = segments.map((TextSegment s) => s.content).toList();
      expect(contents, contains('Chapter IV'));
      expect(
        contents,
        contains('I walked quietly across the frozen courtyard. I knew the watchmen were awake.'),
      );
      expect(contents, contains('Bab V'));
      expect(contents, contains('Angin utara bertiup menembus pepohonan pinus.'));
      expect(contents, isNot(contains('iv')));
      expect(contents, isNot(contains('V')));
      expect(contents, isNot(contains('xii')));
      expect(contents, isNot(contains('- 4 -')));
    });

    test('strips attached leading Roman/Arabic page prefix before opening quote (Game of Thrones p.5 bug)', () {
      final List<ExtractedPage> pages = const <ExtractedPage>[
        ExtractedPage(
          pageNumber: 5,
          rawText: 'V “Kita harus kembali,” Gared mendesak ketika hutan mulai gelap di sekitar mereka.',
        ),
        ExtractedPage(
          pageNumber: 6,
          rawText: 'iv "We should start back," Gared urged as the woods began to grow dark around them.',
        ),
        ExtractedPage(
          pageNumber: 7,
          rawText: '21 “Sudah malam,” katanya pelan.',
        ),
        ExtractedPage(
          pageNumber: 8,
          rawText: 'I walked into the hall without speaking a single word.',
        ),
      ];

      final List<TextSegment> segments = segmenter.segmentPages(
        bookId: 'book-got',
        pages: pages,
      );

      expect(segments.length, 4);
      expect(
        segments[0].content,
        '“Kita harus kembali,” Gared mendesak ketika hutan mulai gelap di sekitar mereka.',
      );
      expect(
        segments[1].content,
        '"We should start back," Gared urged as the woods began to grow dark around them.',
      );
      expect(segments[2].content, '“Sudah malam,” katanya pelan.');
      expect(
        segments[3].content,
        'I walked into the hall without speaking a single word.',
      );
    });
  });

  group('TextSegmenter footnote detection', () {
    test('separates superscript and OCR-flattened footer footnotes into SegmentType.footnote', () {
      final List<ExtractedPage> pages = const <ExtractedPage>[
        ExtractedPage(
          pageNumber: 14,
          rawText:
              '"Atos tuang?"¹ tanya Nenek sambil tersenyum ramah.\n\n'
              '¹ Sudah makan? (Bahasa Sunda)\n'
              '14',
        ),
        ExtractedPage(
          pageNumber: 15,
          rawText:
              '"Atos tuang?" tanya Nenek sambil menyajikan teh hangat.\n'
              '1 Sudah makan? (Bahasa Sunda) yang biasa\n'
              'diucapkan sebagai sapaan akrab.\n'
              '15',
        ),
        ExtractedPage(
          pageNumber: 16,
          rawText:
              'Ia berbisik, "Hatur nuhun."¹ lalu tersenyum.\n'
              '_____\n'
              '[1] Terima kasih. (Bahasa Sunda)\n'
              '* Istilah daerah setempat.',
        ),
      ];

      final List<TextSegment> segments = segmenter.segmentPages(
        bookId: 'book-footnotes',
        pages: pages,
      );

      final List<TextSegment> page14 = segments
          .where((TextSegment s) => s.pageNumber == 14)
          .toList();
      expect(page14.length, 2);
      expect(page14[0].segmentType, SegmentType.body);
      expect(page14[0].content, '"Atos tuang?"¹ tanya Nenek sambil tersenyum ramah.');
      expect(page14[1].segmentType, SegmentType.footnote);
      expect(page14[1].isFootnote, isTrue);
      expect(page14[1].content, '¹ Sudah makan? (Bahasa Sunda)');

      final List<TextSegment> page15 = segments
          .where((TextSegment s) => s.pageNumber == 15)
          .toList();
      expect(page15.length, 2);
      expect(page15[0].segmentType, SegmentType.body);
      expect(
        page15[0].content,
        '"Atos tuang?" tanya Nenek sambil menyajikan teh hangat.',
      );
      expect(page15[1].segmentType, SegmentType.footnote);
      expect(
        page15[1].content,
        '1 Sudah makan? (Bahasa Sunda) yang biasa diucapkan sebagai sapaan akrab.',
      );

      final List<TextSegment> page16 = segments
          .where((TextSegment s) => s.pageNumber == 16)
          .toList();
      expect(page16.length, 3);
      expect(page16[0].segmentType, SegmentType.body);
      expect(page16[0].content, 'Ia berbisik, "Hatur nuhun."¹ lalu tersenyum.');
      expect(page16[1].segmentType, SegmentType.footnote);
      expect(page16[1].content, '[1] Terima kasih. (Bahasa Sunda)');
      expect(page16[2].segmentType, SegmentType.footnote);
      expect(page16[2].content, '* Istilah daerah setempat.');

      // Sequence numbers must remain strictly contiguous across body & footnotes.
      expect(
        segments.map((TextSegment s) => s.sequenceNo).toList(),
        List<int>.generate(segments.length, (int i) => i),
      );
    });

    test('does not misclassify ordinary numbered prose lists as footnotes', () {
      final List<TextSegment> segments = segmenter.segmentPages(
        bookId: 'book-list',
        pages: const <ExtractedPage>[
          ExtractedPage(
            pageNumber: 3,
            rawText:
                'Ada dua pesan dari kepala stasiun:\n'
                '1. Kereta malam berangkat tepat pukul sembilan.\n'
                '2. Simpan tiket sampai tiba di tujuan.',
          ),
        ],
      );

      expect(segments.isNotEmpty, isTrue);
      expect(
        segments.every((TextSegment s) => s.segmentType == SegmentType.body),
        isTrue,
      );
    });
  });

  group('TextSegmenter.segmentPages startingSequenceNo & IncrementalPageCleaner', () {
    test('segmentPages honors startingSequenceNo across body and footnote segments', () {
      final List<TextSegment> segments = segmenter.segmentPages(
        bookId: 'book-resume-seq',
        startingSequenceNo: 10,
        pages: const <ExtractedPage>[
          ExtractedPage(
            pageNumber: 6,
            rawText:
                '"Atos tuang?"¹ tanya Ibu ramah.\n\n'
                'Paragraf kedua di halaman enam.\n'
                '¹ Sudah makan? (Bahasa Sunda)',
          ),
          ExtractedPage(
            pageNumber: 7,
            rawText: 'Paragraf pembuka di halaman tujuh.',
          ),
        ],
      );

      expect(segments.length, 4);
      expect(segments.map((TextSegment s) => s.sequenceNo).toList(), <int>[
        10,
        11,
        12,
        13,
      ]);
      expect(segments[2].segmentType, SegmentType.footnote);
    });

    test('IncrementalPageCleaner strips OCR-noisy watermarks across batches and remembers them for short tail batches', () {
      final IncrementalPageCleaner cleaner = IncrementalPageCleaner(
        totalDocumentPages: 7,
      );

      final CleanedPagesResult batch1 = cleaner.cleanBatch(const <ExtractedPage>[
        ExtractedPage(
          pageNumber: 1,
          rawText:
              'tidak untuk diperjualbelikan\n'
              'V “Kita harus kembali,” Gared mendesak pelan.\n'
              'koleksi pribadi\n'
              '1',
        ),
        ExtractedPage(
          pageNumber: 2,
          rawText:
              'Tidak untuk diperjual belikan.\n'
              'Angin dingin berhembus di antara pepohonan.\n'
              'Koleksi  pribadi\n'
              '- 2 -',
        ),
        ExtractedPage(
          pageNumber: 3,
          rawText:
              'TIDAK UNTUK DIPERJUAL-BELIKAN\n'
              'Salju tipis menutupi jalan setapak.\n'
              'koleksi, pribadi!\n'
              'iii',
        ),
        ExtractedPage(
          pageNumber: 4,
          rawText:
              'tidak untuk diperjualbelikan\n'
              'Mereka berhenti di tepi sungai beku.\n'
              'koleksi pribadi\n'
              'Halaman 4',
        ),
        ExtractedPage(
          pageNumber: 5,
          rawText:
              'Tidak untuk diperjualbelikan\n'
              'Cahaya obor berpendar redup dalam kabut.\n'
              'KOLEKSI PRIBADI\n'
              '5',
        ),
      ]);

      expect(batch1.removedRepeatedWatermark, isTrue);
      expect(batch1.pages.length, 5);
      expect(
        batch1.pages.first.rawText.trim(),
        '“Kita harus kembali,” Gared mendesak pelan.',
      );
      for (final ExtractedPage page in batch1.pages) {
        expect(page.rawText.toLowerCase(), isNot(contains('diperjual')));
        expect(page.rawText.toLowerCase(), isNot(contains('koleksi')));
        expect(page.rawText, isNot(contains('Halaman 4')));
        expect(page.rawText, isNot(contains('- 2 -')));
      }

      // Short final 2-page batch must still strip the watermark discovered in batch 1
      final CleanedPagesResult batch2 = cleaner.cleanBatch(const <ExtractedPage>[
        ExtractedPage(
          pageNumber: 6,
          rawText:
              'tidak untuk diperjual  belikan\n'
              'Suara serigala terdengar jauh dari balik bukit.\n'
              'Koleksi pribadi\n'
              'Page 6 of 7',
        ),
        ExtractedPage(
          pageNumber: 7,
          rawText:
              'TIDAK UNTUK DIPERJUALBELIKAN\n'
              'Bab pertama berakhir dalam kesunyian malam.\n'
              'koleksi pribadi\n'
              '7',
        ),
      ]);

      expect(batch2.removedRepeatedWatermark, isTrue);
      expect(batch2.pages.length, 2);
      expect(
        batch2.pages[0].rawText.trim(),
        'Suara serigala terdengar jauh dari balik bukit.',
      );
      expect(
        batch2.pages[1].rawText.trim(),
        'Bab pertama berakhir dalam kesunyian malam.',
      );
    });

    test('IncrementalPageCleaner honors initialBoilerplateKeys on a short resumed batch and detects watermarks after blank frontmatter', () {
      // Case A: short resumed tail batch with initialBoilerplateKeys
      final IncrementalPageCleaner resumedCleaner = IncrementalPageCleaner(
        totalDocumentPages: 10,
        initialBoilerplateKeys: const <String>{
          'tidak untuk diperjualbelikan',
        },
      );
      final CleanedPagesResult tail = resumedCleaner.cleanBatch(
        const <ExtractedPage>[
          ExtractedPage(
            pageNumber: 9,
            rawText:
                'Tidak untuk diperjual-belikan.\n'
                'Kalimat kesembilan yang bersih.\n'
                '9',
          ),
          ExtractedPage(
            pageNumber: 10,
            rawText:
                'TIDAK UNTUK DIPERJUAL BELIKAN\n'
                'Kalimat kesepuluh penutup bab.\n'
                '10',
          ),
        ],
      );
      expect(tail.removedRepeatedWatermark, isTrue);
      expect(tail.pages[0].rawText.trim(), 'Kalimat kesembilan yang bersih.');
      expect(tail.pages[1].rawText.trim(), 'Kalimat kesepuluh penutup bab.');

      // Case B: 5 blank cover pages followed by 5 watermarked story pages
      final IncrementalPageCleaner blankFrontCleaner = IncrementalPageCleaner(
        totalDocumentPages: 10,
      );
      final CleanedPagesResult blankBatch = blankFrontCleaner.cleanBatch(
        List<ExtractedPage>.generate(
          5,
          (int i) => ExtractedPage(pageNumber: i + 1, rawText: '   '),
        ),
      );
      expect(blankBatch.removedRepeatedWatermark, isFalse);

      final CleanedPagesResult storyBatch = blankFrontCleaner.cleanBatch(
        List<ExtractedPage>.generate(
          5,
          (int i) => ExtractedPage(
            pageNumber: i + 6,
            rawText:
                'Koleksi Pribadi Narra\n'
                'Isi cerita halaman ${i + 6} dengan narasi lengkap.\n'
                '${i + 6}',
          ),
        ),
      );
      expect(storyBatch.removedRepeatedWatermark, isTrue);
      for (final ExtractedPage page in storyBatch.pages) {
        expect(page.rawText.toLowerCase(), isNot(contains('koleksi pribadi')));
        expect(page.rawText, contains('Isi cerita halaman'));
      }
    });

    test('IncrementalPageCleaner preserves rare lines appearing on fewer than 60% of pages', () {
      final IncrementalPageCleaner cleaner = IncrementalPageCleaner(
        totalDocumentPages: 5,
      );
      final CleanedPagesResult res = cleaner.cleanBatch(const <ExtractedPage>[
        ExtractedPage(pageNumber: 1, rawText: 'Rare motif\nPage one prose.'),
        ExtractedPage(pageNumber: 2, rawText: 'Rare motif\nPage two prose.'),
        ExtractedPage(pageNumber: 3, rawText: 'Page three prose.'),
        ExtractedPage(pageNumber: 4, rawText: 'Page four prose.'),
        ExtractedPage(pageNumber: 5, rawText: 'Page five prose.'),
      ]);
      expect(res.removedRepeatedWatermark, isFalse);
      expect(res.pages.first.rawText, contains('Rare motif'));
    });
  });
}
