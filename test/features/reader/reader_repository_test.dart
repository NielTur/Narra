import 'package:flutter_test/flutter_test.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/bookmark_dao.dart';
import 'package:narra/database/daos/progress_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/reader/data/reader_repository.dart';
import 'package:narra/features/reader/domain/bookmark.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late AppDatabase appDb;
  late BookDao bookDao;
  late SegmentDao segmentDao;
  late ProgressDao progressDao;
  late BookmarkDao bookmarkDao;
  late ReaderRepository repository;
  late int progressRevisionBumps;
  late int idCounter;
  late DateTime currentTime;

  Book makeBook({
    String id = 'book-reader-1',
    String title = 'Langit di Atas Pelabuhan',
    int pageCount = 6,
    int segmentCount = 5,
  }) {
    return Book(
      id: id,
      title: title,
      author: 'Raka Pratama',
      sourceUri: 'content://providers/$id.pdf',
      localPath: '/vault/books/$id.pdf',
      fileName: '$id.pdf',
      fileSize: 512000,
      pageCount: pageCount,
      segmentCount: segmentCount,
      importStatus: BookImportStatus.ready,
      createdAt: DateTime.utc(2026, 12, 20, 8, 0),
      updatedAt: DateTime.utc(2026, 12, 20, 8, 0),
    );
  }

  TextSegment makeSegment({
    required String id,
    required int sequenceNo,
    required String content,
    String bookId = 'book-reader-1',
    int? pageNumber = 1,
  }) {
    return TextSegment(
      id: id,
      bookId: bookId,
      sequenceNo: sequenceNo,
      pageNumber: pageNumber,
      paragraphIndex: sequenceNo,
      content: content,
      charCount: content.length,
      createdAt: DateTime.utc(2026, 12, 20, 8, 0),
    );
  }

  setUp(() async {
    appDb = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      inMemory: true,
    );
    bookDao = BookDao(appDb);
    segmentDao = SegmentDao(appDb);
    progressDao = ProgressDao(appDb);
    bookmarkDao = BookmarkDao(appDb);
    progressRevisionBumps = 0;
    idCounter = 0;
    currentTime = DateTime.utc(2026, 12, 23, 12, 0, 0);

    repository = ReaderRepository(
      bookDao: bookDao,
      segmentDao: segmentDao,
      progressDao: progressDao,
      bookmarkDao: bookmarkDao,
      onProgressSaved: () => progressRevisionBumps++,
      idGenerator: () => 'gen-id-${++idCounter}',
      clock: () => currentTime,
    );

    await appDb.database;
  });

  tearDown(() async {
    await appDb.close();
  });

  group('ChapterDetector heuristics', () {
    test('detects Indonesian, English, Roman, Prolog/Epilog, and short uppercase headings', () {
      final List<TextSegment> segments = <TextSegment>[
        makeSegment(id: 's0', sequenceNo: 0, pageNumber: 1, content: 'Prolog'),
        makeSegment(
          id: 's1',
          sequenceNo: 1,
          pageNumber: 1,
          content: 'Hujan turun perlahan menyapu dermaga kayu yang sunyi.',
        ),
        makeSegment(
          id: 's2',
          sequenceNo: 2,
          pageNumber: 2,
          content: 'Bab 1: Keberangkatan',
        ),
        makeSegment(
          id: 's3',
          sequenceNo: 3,
          pageNumber: 2,
          content: '"Kita berangkat sebelum fajar," kata nakhoda.',
        ),
        makeSegment(
          id: 's4',
          sequenceNo: 4,
          pageNumber: 3,
          content: 'Chapter 2 - Storm at Sea',
        ),
        makeSegment(
          id: 's5',
          sequenceNo: 5,
          pageNumber: 4,
          content: 'Bagian I: Pulau Tersembunyi',
        ),
        makeSegment(
          id: 's6',
          sequenceNo: 6,
          pageNumber: 5,
          content: 'MALAM TERAKHIR',
        ),
        makeSegment(
          id: 's7',
          sequenceNo: 7,
          pageNumber: 6,
          content: 'Epilog',
        ),
      ];

      final List<ChapterEntry> detected = ChapterDetector.detect(segments);

      expect(
        detected.map((ChapterEntry c) => c.title).toList(),
        <String>[
          'Prolog',
          'Bab 1: Keberangkatan',
          'Chapter 2 - Storm at Sea',
          'Bagian I: Pulau Tersembunyi',
          'MALAM TERAKHIR',
          'Epilog',
        ],
      );
      expect(
        detected.map((ChapterEntry c) => c.segmentIndex).toList(),
        <int>[0, 2, 4, 5, 6, 7],
      );
      expect(
        detected.map((ChapterEntry c) => c.pageNumber).toList(),
        <int?>[1, 2, 3, 4, 5, 6],
      );
    });

    test('gracefully returns empty list when PDF has no chapter headings', () {
      final List<TextSegment> proseOnly = <TextSegment>[
        makeSegment(
          id: 'p0',
          sequenceNo: 0,
          pageNumber: 1,
          content:
              'Dokumen ini hanya berisi paragraf narasi panjang tanpa judul bab sama sekali.',
        ),
        makeSegment(
          id: 'p1',
          sequenceNo: 1,
          pageNumber: 1,
          content: '"BERHENTI!" teriak penjaga gerbang itu dengan keras.',
        ),
        makeSegment(
          id: 'p2',
          sequenceNo: 2,
          pageNumber: 2,
          content:
              'Semua orang kembali terdiam dan menatap jalan berbatu di hadapan mereka.',
        ),
      ];

      expect(ChapterDetector.detect(proseOnly), isEmpty);
      expect(ChapterDetector.detect(const <TextSegment>[]), isEmpty);
    });

    test('suppresses excessive uppercase noise in all-caps documents while retaining explicit chapters', () {
      final List<TextSegment> noisySegments = <TextSegment>[
        makeSegment(id: 'n0', sequenceNo: 0, pageNumber: 1, content: 'BAB 1'),
        for (int i = 1; i <= 12; i++)
          makeSegment(
            id: 'n$i',
            sequenceNo: i,
            pageNumber: (i ~/ 3) + 1,
            content: 'HEADER BARIS $i',
          ),
      ];

      final List<ChapterEntry> detected = ChapterDetector.detect(noisySegments);
      expect(detected.length, 1);
      expect(detected.single.title, 'BAB 1');
      expect(detected.single.segmentIndex, 0);
    });
  });

  group('ReaderRepository progress & bookmarks', () {
    test('loads book bundle, saves progress with last_opened_at, and bumps revision callback', () async {
      final Book book = makeBook();
      final List<TextSegment> segments = <TextSegment>[
        makeSegment(id: 'seg-0', sequenceNo: 0, pageNumber: 1, content: 'Prolog'),
        makeSegment(
          id: 'seg-1',
          sequenceNo: 1,
          pageNumber: 1,
          content: 'Paragraf pertama cerita.',
        ),
        makeSegment(
          id: 'seg-2',
          sequenceNo: 2,
          pageNumber: 2,
          content: 'Bab 1: Pelabuhan',
        ),
        makeSegment(
          id: 'seg-3',
          sequenceNo: 3,
          pageNumber: 2,
          content: 'Paragraf keempat di halaman dua.',
        ),
        makeSegment(
          id: 'seg-4',
          sequenceNo: 4,
          pageNumber: 3,
          content: 'Paragraf terakhir di halaman tiga.',
        ),
      ];

      await bookDao.insertBook(book);
      await segmentDao.insertSegmentsBatch(segments);

      // Initially no progress exists
      final ReaderBookData? initialBundle = await repository.loadBookData(book.id);
      expect(initialBundle, isNotNull);
      expect(initialBundle!.book, book);
      expect(initialBundle.segments.length, 5);
      expect(initialBundle.progress, isNull);
      expect(initialBundle.chapters.length, 2);

      // Save progress at segment index 2 (middle: 2 / 4 = 0.5)
      final ReadingProgress saved1 = await repository.saveProgress(
        bookId: book.id,
        segmentIndex: 2,
        segments: segments,
      );
      expect(saved1.currentSegmentIndex, 2);
      expect(saved1.currentSegmentId, 'seg-2');
      expect(saved1.currentPage, 2);
      expect(saved1.progressPercent, closeTo(0.5, 0.0001));
      expect(saved1.lastOpenedAt, currentTime);
      expect(progressRevisionBumps, 1);

      // Advance time and update progress to final segment (index 4 -> 100%)
      currentTime = currentTime.add(const Duration(minutes: 15));
      final ReadingProgress saved2 = await repository.saveProgress(
        bookId: book.id,
        segmentIndex: 4,
        segments: segments,
      );
      expect(saved2.id, saved1.id);
      expect(saved2.currentSegmentIndex, 4);
      expect(saved2.currentSegmentId, 'seg-4');
      expect(saved2.currentPage, 3);
      expect(saved2.progressPercent, closeTo(1.0, 0.0001));
      expect(saved2.lastOpenedAt, currentTime);
      expect(progressRevisionBumps, 2);

      // Reload bundle and verify persisted progress restores accurately
      final ReaderBookData? reloaded = await repository.loadBookData(book.id);
      expect(reloaded!.progress, isNotNull);
      expect(reloaded.progress!.currentSegmentIndex, 4);
      expect(reloaded.progress!.currentSegmentId, 'seg-4');
      expect(reloaded.progress!.currentPage, 3);
      expect(reloaded.progress!.progressPercent, closeTo(1.0, 0.0001));
      expect(reloaded.progress!.lastOpenedAt, currentTime);
    });

    test('supports adding, listing, toggling, and deleting bookmarks cleanly', () async {
      final Book book = makeBook();
      final List<TextSegment> segments = <TextSegment>[
        makeSegment(
          id: 'seg-0',
          sequenceNo: 0,
          pageNumber: 1,
          content: '   Kalimat pembuka   yang   sangat menarik untuk ditandai.  ',
        ),
        makeSegment(
          id: 'seg-1',
          sequenceNo: 1,
          pageNumber: 3,
          content: 'Adegan puncak ketika badai menghantam kapal di tengah malam.',
        ),
      ];

      await bookDao.insertBook(book);
      await segmentDao.insertSegmentsBatch(segments);

      // Add first bookmark with label
      final Bookmark bm1 = await repository.addBookmark(
        bookId: book.id,
        segment: segments[0],
        label: 'Kutipan favorit',
      );
      expect(bm1.bookId, book.id);
      expect(bm1.segmentId, 'seg-0');
      expect(bm1.pageNumber, 1);
      expect(bm1.label, 'Kutipan favorit');
      expect(
        bm1.excerpt,
        'Kalimat pembuka yang sangat menarik untuk ditandai.',
      );

      // Adding again for same segment without label returns existing without duplicating
      final Bookmark duplicate = await repository.addBookmark(
        bookId: book.id,
        segment: segments[0],
      );
      expect(duplicate.id, bm1.id);

      // Advance clock and add second bookmark
      currentTime = currentTime.add(const Duration(minutes: 5));
      final Bookmark bm2 = await repository.addBookmark(
        bookId: book.id,
        segment: segments[1],
      );

      // List returns newest first
      final List<Bookmark> listed = await repository.getBookmarks(book.id);
      expect(listed.length, 2);
      expect(listed.first.id, bm2.id);
      expect(listed.last.id, bm1.id);

      // Toggle removes existing bookmark and returns null
      final Bookmark? toggledOff = await repository.toggleBookmark(
        bookId: book.id,
        segment: segments[1],
      );
      expect(toggledOff, isNull);
      expect((await repository.getBookmarks(book.id)).length, 1);

      // Delete remaining bookmark
      await repository.deleteBookmark(bm1.id);
      expect(await repository.getBookmarks(book.id), isEmpty);
    });

    test('returns null from loadBookData when bookId does not exist', () async {
      final ReaderBookData? missing = await repository.loadBookData(
        'non-existent-book',
      );
      expect(missing, isNull);
    });

    test('saves and restores page-based progress for image-only scan PDFs (segments empty)', () async {
      final Book scanBook = makeBook(
        id: 'book-scan-308',
        title: 'Novel Scan 308 Halaman',
        pageCount: 308,
        segmentCount: 0,
      );
      await bookDao.insertBook(scanBook);

      final ReadingProgress mid = await repository.saveProgress(
        bookId: scanBook.id,
        segmentIndex: 0,
        segments: const <TextSegment>[],
        pageNumberOverride: 154,
        totalPages: 308,
      );
      expect(mid.currentPage, 154);
      expect(mid.currentSegmentId, isNull);
      expect(mid.currentSegmentIndex, 0);
      expect(mid.progressPercent, closeTo(0.5, 0.0001));
      expect(progressRevisionBumps, 1);

      // Even without explicit totalPages, resolves from BookDao.pageCount
      final ReadingProgress end = await repository.saveProgress(
        bookId: scanBook.id,
        segmentIndex: 0,
        segments: const <TextSegment>[],
        pageNumberOverride: 308,
      );
      expect(end.currentPage, 308);
      expect(end.progressPercent, closeTo(1.0, 0.0001));

      final ReaderBookData? reloaded = await repository.loadBookData(
        scanBook.id,
      );
      expect(reloaded, isNotNull);
      expect(reloaded!.segments, isEmpty);
      expect(reloaded.chapters, isEmpty);
      expect(reloaded.progress?.currentPage, 308);
      expect(reloaded.progress?.progressPercent, closeTo(1.0, 0.0001));
    });
  });
}
