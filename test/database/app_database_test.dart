import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/bookmark_dao.dart';
import 'package:narra/database/daos/narration_metadata_dao.dart';
import 'package:narra/database/daos/progress_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/database/daos/settings_dao.dart';
import 'package:narra/database/db_schema.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';
import 'package:narra/features/narration/domain/narration_metadata.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/reader/domain/bookmark.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late AppDatabase appDb;
  late BookDao bookDao;
  late SegmentDao segmentDao;
  late ProgressDao progressDao;
  late BookmarkDao bookmarkDao;
  late NarrationMetadataDao narrationDao;
  late SettingsDao settingsDao;

  final DateTime baseTime = DateTime.utc(2026, 12, 23, 10, 0, 0);

  Book makeBook({
    String id = 'book-1',
    String title = 'Midnight Archive',
    String? author = 'A. Novelist',
    BookImportStatus status = BookImportStatus.ready,
    DateTime? createdAt,
  }) {
    final DateTime ts = createdAt ?? baseTime;
    return Book(
      id: id,
      title: title,
      author: author,
      sourceUri: 'content://com.android.providers/$id.pdf',
      localPath: '/app/support/books/$id.pdf',
      fileName: '$id.pdf',
      fileSize: 204800,
      pageCount: 12,
      segmentCount: 3,
      coverPath: '/app/support/covers/$id.png',
      importStatus: status,
      createdAt: ts,
      updatedAt: ts,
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
    narrationDao = NarrationMetadataDao(appDb);
    settingsDao = SettingsDao(appDb);
    await appDb.database;
  });

  tearDown(() async {
    await appDb.close();
  });

  test('enables PRAGMA foreign_keys and seeds default user_settings without API key column', () async {
    final Database rawDb = await appDb.database;
    final List<Map<String, Object?>> fkRows = await rawDb.rawQuery(
      'PRAGMA foreign_keys',
    );
    expect(fkRows.single.values.first, 1);

    final List<Map<String, Object?>> tableInfo = await rawDb.rawQuery(
      'PRAGMA table_info(${DbSchema.tableUserSettings})',
    );
    final List<String> columns = tableInfo
        .map((Map<String, Object?> r) => r['name']! as String)
        .toList();
    expect(columns, isNot(contains('api_key')));
    expect(columns, isNot(contains('gemini_api_key')));
    expect(columns, contains(DbSchema.colAiAnalysisEnabled));
    expect(columns, contains(DbSchema.colAiConsentAccepted));
    expect(columns, contains(DbSchema.colUseGeminiTts));
    expect(columns, contains(DbSchema.colGeminiVoiceName));
    expect(columns, contains(DbSchema.colReadFootnotesAloud));
    expect(columns, contains(DbSchema.colNaturalOfflineProsody));

    final List<Map<String, Object?>> segmentTableInfo = await rawDb.rawQuery(
      'PRAGMA table_info(${DbSchema.tableTextSegments})',
    );
    final List<String> segmentColumns = segmentTableInfo
        .map((Map<String, Object?> r) => r['name']! as String)
        .toList();
    expect(segmentColumns, contains(DbSchema.colSegmentType));

    final List<Map<String, Object?>> bookTableInfo = await rawDb.rawQuery(
      'PRAGMA table_info(${DbSchema.tableBooks})',
    );
    final List<String> bookColumns = bookTableInfo
        .map((Map<String, Object?> r) => r['name']! as String)
        .toList();
    expect(bookColumns, contains(DbSchema.colIsScannedPdf));
    expect(bookColumns, contains(DbSchema.colOcrCompletedPages));

    final List<Map<String, Object?>> versionRows = await rawDb.rawQuery(
      'PRAGMA user_version',
    );
    expect(versionRows.single.values.first, DbSchema.databaseVersion);
    expect(DbSchema.databaseVersion, 5);

    final UserSettings settings = await settingsDao.getSettings();
    expect(settings.id, UserSettings.defaultId);
    expect(settings.adaptivePacingEnabled, isTrue);
    expect(settings.baseRate, AppLimits.defaultBaseRate);
    expect(settings.pitch, AppLimits.defaultPitch);
    expect(settings.appTheme, AppThemeMode.dark);
    expect(settings.readerTheme, ReaderThemeMode.dark);
    expect(settings.fontSize, AppLimits.defaultFontSize);
    expect(settings.autoScrollEnabled, isTrue);
    expect(settings.aiAnalysisEnabled, isFalse);
    expect(settings.aiConsentAccepted, isFalse);
    expect(settings.useGeminiTts, isFalse);
    expect(settings.geminiVoiceName, AppLimits.defaultGeminiVoiceName);
    expect(settings.readFootnotesAloud, isTrue);
    expect(settings.naturalOfflineProsody, isTrue);
  });

  test('supports user_settings update and reset', () async {
    final UserSettings initial = await settingsDao.getSettings();
    final UserSettings updated = initial.copyWith(
      adaptivePacingEnabled: false,
      baseRate: 1.35,
      selectedVoice: 'en-us-x-sfg-local',
      pitch: 1.1,
      appTheme: AppThemeMode.light,
      readerTheme: ReaderThemeMode.sepia,
      fontSize: 22.0,
      autoScrollEnabled: false,
      aiAnalysisEnabled: true,
      aiConsentAccepted: true,
      useGeminiTts: true,
      geminiVoiceName: 'Charon',
      readFootnotesAloud: false,
      naturalOfflineProsody: false,
      updatedAt: baseTime.add(const Duration(minutes: 5)),
    );

    await settingsDao.saveSettings(updated);
    final UserSettings loaded = await settingsDao.getSettings();
    expect(loaded, updated);
    expect(loaded.useGeminiTts, isTrue);
    expect(loaded.geminiVoiceName, 'Charon');
    expect(loaded.readFootnotesAloud, isFalse);
    expect(loaded.naturalOfflineProsody, isFalse);

    final UserSettings reset = await settingsDao.resetToDefaults();
    expect(reset.adaptivePacingEnabled, isTrue);
    expect(reset.appTheme, AppThemeMode.dark);
    expect(reset.readerTheme, ReaderThemeMode.dark);
    expect(reset.selectedVoice, isNull);
    expect(reset.useGeminiTts, isFalse);
    expect(reset.geminiVoiceName, AppLimits.defaultGeminiVoiceName);
    expect(reset.readFootnotesAloud, isTrue);
    expect(reset.naturalOfflineProsody, isTrue);
  });

  test('supports books CRUD, status update, and case-insensitive search', () async {
    final Book book1 = makeBook(
      id: 'b-1',
      title: 'The Quiet Harbour',
      author: 'Nadia Tan',
      createdAt: baseTime,
    );
    final Book book2 = makeBook(
      id: 'b-2',
      title: 'Senja di Pelabuhan',
      author: 'Budi Santoso',
      status: BookImportStatus.pending,
      createdAt: baseTime.add(const Duration(minutes: 1)),
    );

    await bookDao.insertBook(book1);
    await bookDao.insertBook(book2);

    expect(await bookDao.countBooks(), 2);
    expect((await bookDao.getAllBooks()).map((Book b) => b.id), <String>[
      'b-2',
      'b-1',
    ]);

    await bookDao.updateImportStatus(
      bookId: 'b-2',
      status: BookImportStatus.ready,
      pageCount: 44,
      segmentCount: 190,
      clearErrorMessage: true,
      updatedAt: baseTime.add(const Duration(minutes: 2)),
    );

    final Book? refreshed = await bookDao.getBookById('b-2');
    expect(refreshed, isNotNull);
    expect(refreshed!.importStatus, BookImportStatus.ready);
    expect(refreshed.pageCount, 44);
    expect(refreshed.segmentCount, 190);

    final List<Book> titleMatches = await bookDao.searchBooks('harbour');
    expect(titleMatches.map((Book b) => b.id), <String>['b-1']);

    final List<Book> authorMatches = await bookDao.searchBooks('santoso');
    expect(authorMatches.map((Book b) => b.id), <String>['b-2']);
  });

  test('supports transactional batch insert and ordered retrieval for text_segments', () async {
    await bookDao.insertBook(makeBook(id: 'book-seg'));

    final List<TextSegment> batch = List<TextSegment>.generate(25, (int i) {
      final String text = 'Segment number $i on page ${(i ~/ 5) + 1}.';
      return TextSegment(
        id: 'seg-$i',
        bookId: 'book-seg',
        sequenceNo: i,
        pageNumber: (i ~/ 5) + 1,
        paragraphIndex: i % 5,
        content: text,
        charCount: text.length,
        startOffset: i * 40,
        endOffset: i * 40 + text.length,
        segmentType: i == 24 ? SegmentType.footnote : SegmentType.body,
        createdAt: baseTime,
      );
    });

    await segmentDao.insertSegmentsBatch(batch);

    expect(await segmentDao.countSegmentsForBook('book-seg'), 25);

    final List<TextSegment> all = await segmentDao.getSegmentsForBook('book-seg');
    expect(all.length, 25);
    expect(all.first.sequenceNo, 0);
    expect(all.first.segmentType, SegmentType.body);
    expect(all.last.sequenceNo, 24);
    expect(all.last.segmentType, SegmentType.footnote);

    final List<TextSegment> page2 = await segmentDao.getSegmentsByPage('book-seg', 2);
    expect(page2.length, 5);
    expect(page2.first.sequenceNo, 5);
    expect(page2.last.sequenceNo, 9);

    final List<TextSegment> window = await segmentDao.getSegmentWindow(
      bookId: 'book-seg',
      startSequenceNo: 10,
      count: 4,
    );
    expect(window.map((TextSegment s) => s.sequenceNo), <int>[10, 11, 12, 13]);
  });

  test('upserts reading_progress cleanly on book_id conflict and tracks most recently opened', () async {
    await bookDao.insertBook(makeBook(id: 'book-a'));
    await bookDao.insertBook(makeBook(id: 'book-b'));

    final ReadingProgress first = ReadingProgress(
      id: 'prog-1',
      bookId: 'book-a',
      currentPage: 1,
      currentSegmentId: 'seg-0',
      currentSegmentIndex: 0,
      progressPercent: 0.05,
      lastOpenedAt: baseTime,
      updatedAt: baseTime,
    );
    await progressDao.upsertProgress(first);

    // Upsert same book_id with a different id and updated position.
    final ReadingProgress second = ReadingProgress(
      id: 'prog-new-id',
      bookId: 'book-a',
      currentPage: 4,
      currentSegmentId: 'seg-12',
      currentSegmentIndex: 12,
      progressPercent: 0.42,
      lastOpenedAt: baseTime.add(const Duration(minutes: 10)),
      updatedAt: baseTime.add(const Duration(minutes: 10)),
    );
    await progressDao.upsertProgress(second);

    final ReadingProgress? loadedA = await progressDao.getProgressForBook('book-a');
    expect(loadedA, isNotNull);
    expect(loadedA!.currentPage, 4);
    expect(loadedA.currentSegmentId, 'seg-12');
    expect(loadedA.currentSegmentIndex, 12);
    expect(loadedA.progressPercent, closeTo(0.42, 0.0001));

    await progressDao.upsertProgress(
      ReadingProgress(
        id: 'prog-b',
        bookId: 'book-b',
        currentPage: 2,
        currentSegmentId: 'seg-b-3',
        currentSegmentIndex: 3,
        progressPercent: 0.2,
        lastOpenedAt: baseTime.add(const Duration(minutes: 25)),
        updatedAt: baseTime.add(const Duration(minutes: 25)),
      ),
    );

    final ReadingProgress? mostRecent = await progressDao.getMostRecentlyOpened();
    expect(mostRecent?.bookId, 'book-b');
    expect((await progressDao.getAllProgress()).length, 2);
  });

  test('supports narration_metadata and bookmarks CRUD and cascades delete on book removal', () async {
    await bookDao.insertBook(makeBook(id: 'book-cascade'));

    final List<TextSegment> segments = <TextSegment>[
      TextSegment(
        id: 'seg-c1',
        bookId: 'book-cascade',
        sequenceNo: 0,
        pageNumber: 1,
        paragraphIndex: 0,
        content: '"Run now!" she shouted across the courtyard.',
        charCount: 44,
        startOffset: 0,
        endOffset: 44,
        createdAt: baseTime,
      ),
      TextSegment(
        id: 'seg-c2',
        bookId: 'book-cascade',
        sequenceNo: 1,
        pageNumber: 1,
        paragraphIndex: 1,
        content: 'Silence settled over the dark hallway.',
        charCount: 38,
        startOffset: 46,
        endOffset: 84,
        createdAt: baseTime,
      ),
    ];
    await segmentDao.insertSegmentsBatch(segments);

    await progressDao.upsertProgress(
      ReadingProgress(
        id: 'prog-c',
        bookId: 'book-cascade',
        currentPage: 1,
        currentSegmentId: 'seg-c2',
        currentSegmentIndex: 1,
        progressPercent: 0.5,
        lastOpenedAt: baseTime,
        updatedAt: baseTime,
      ),
    );

    await narrationDao.upsertMetadataBatch(<NarrationMetadata>[
      NarrationMetadata(
        id: 'nm-1',
        segmentId: 'seg-c1',
        mood: NarrationMood.action,
        intensity: 0.85,
        rateMultiplier: 1.10,
        pitchAdjustment: 0.03,
        pauseAfterMs: 150,
        source: NarrationSource.ruleBased,
        confidence: 0.72,
        analysisVersion: 'rule-v1',
        updatedAt: baseTime,
      ),
      NarrationMetadata(
        id: 'nm-2',
        segmentId: 'seg-c2',
        mood: NarrationMood.tense,
        intensity: 0.78,
        rateMultiplier: 0.90,
        pitchAdjustment: -0.03,
        pauseAfterMs: 600,
        source: NarrationSource.ai,
        confidence: 0.88,
        analysisVersion: 'gemini-v1',
        updatedAt: baseTime,
      ),
    ]);

    final Bookmark bookmark = Bookmark(
      id: 'bm-1',
      bookId: 'book-cascade',
      segmentId: 'seg-c2',
      pageNumber: 1,
      label: 'Cliffhanger',
      excerpt: 'Silence settled over the dark hallway.',
      createdAt: baseTime,
    );
    await bookmarkDao.insertBookmark(bookmark);

    // Verify metadata and bookmark reads before cascade delete
    final Map<String, NarrationMetadata> bookMeta =
        await narrationDao.getAllForBook('book-cascade');
    expect(bookMeta.length, 2);
    expect(bookMeta['seg-c1']!.mood, NarrationMood.action);
    expect(bookMeta['seg-c2']!.mood, NarrationMood.tense);

    expect(await bookmarkDao.isSegmentBookmarked('seg-c2'), isTrue);
    expect((await bookmarkDao.getBookmarksForBook('book-cascade')).single, bookmark);

    // Verify selective cache clearing by source works
    final int clearedAi = await narrationDao.clearAllCache(
      source: NarrationSource.ai,
    );
    expect(clearedAi, 1);
    expect(await narrationDao.getBySegmentId('seg-c2'), isNull);
    expect(await narrationDao.getBySegmentId('seg-c1'), isNotNull);

    // Delete parent book and assert full CASCADE cleanup across all child tables
    final int deletedBooks = await bookDao.deleteBook('book-cascade');
    expect(deletedBooks, 1);
    expect(await bookDao.getBookById('book-cascade'), isNull);
    expect(await progressDao.getProgressForBook('book-cascade'), isNull);
    expect(await segmentDao.countSegmentsForBook('book-cascade'), 0);
    expect(await narrationDao.getBySegmentId('seg-c1'), isNull);
    expect(await bookmarkDao.getBookmarksForBook('book-cascade'), isEmpty);
  });

  test('migrates existing schema v1 database to v2 without losing books or settings', () async {
    final Directory tempDir = await Directory.systemTemp.createTemp(
      'narra_v1_migration_test_',
    );
    final String dbPath = p.join(tempDir.path, 'narra_v1.db');
    AppDatabase? migratedAppDb;

    try {
      // 1. Create a genuine v1 database (user_settings without Gemini TTS columns).
      final Database v1Db = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 1,
          singleInstance: false,
          onConfigure: (Database db) async {
            await db.execute('PRAGMA foreign_keys = ON');
          },
          onCreate: (Database db, int version) async {
            await db.execute('''
              CREATE TABLE books (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                author TEXT,
                source_uri TEXT NOT NULL,
                local_path TEXT NOT NULL,
                file_name TEXT NOT NULL,
                file_size INTEGER NOT NULL,
                page_count INTEGER NOT NULL DEFAULT 0,
                segment_count INTEGER NOT NULL DEFAULT 0,
                cover_path TEXT,
                import_status TEXT NOT NULL DEFAULT 'pending',
                error_message TEXT,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE reading_progress (
                id TEXT PRIMARY KEY,
                book_id TEXT NOT NULL UNIQUE,
                current_page INTEGER NOT NULL DEFAULT 1,
                current_segment_id TEXT,
                current_segment_index INTEGER NOT NULL DEFAULT 0,
                progress_percent REAL NOT NULL DEFAULT 0.0,
                last_opened_at TEXT NOT NULL,
                updated_at TEXT NOT NULL,
                FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE text_segments (
                id TEXT PRIMARY KEY,
                book_id TEXT NOT NULL,
                sequence_no INTEGER NOT NULL,
                page_number INTEGER,
                paragraph_index INTEGER NOT NULL,
                content TEXT NOT NULL,
                char_count INTEGER NOT NULL,
                start_offset INTEGER,
                end_offset INTEGER,
                created_at TEXT NOT NULL,
                FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE narration_metadata (
                id TEXT PRIMARY KEY,
                segment_id TEXT NOT NULL UNIQUE,
                mood TEXT NOT NULL DEFAULT 'unknown',
                intensity REAL NOT NULL DEFAULT 0.25,
                rate_multiplier REAL NOT NULL DEFAULT 1.0,
                pitch_adjustment REAL,
                pause_after_ms INTEGER NOT NULL DEFAULT 300,
                source TEXT NOT NULL DEFAULT 'fallback',
                confidence REAL,
                analysis_version TEXT NOT NULL DEFAULT 'rule-v1',
                updated_at TEXT NOT NULL,
                FOREIGN KEY (segment_id) REFERENCES text_segments(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE bookmarks (
                id TEXT PRIMARY KEY,
                book_id TEXT NOT NULL,
                segment_id TEXT NOT NULL,
                page_number INTEGER NOT NULL,
                label TEXT,
                excerpt TEXT,
                created_at TEXT NOT NULL,
                FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE,
                FOREIGN KEY (segment_id) REFERENCES text_segments(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE user_settings (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                adaptive_pacing_enabled INTEGER NOT NULL DEFAULT 1,
                base_rate REAL NOT NULL DEFAULT 1.0,
                selected_voice TEXT,
                pitch REAL NOT NULL DEFAULT 1.0,
                app_theme TEXT NOT NULL DEFAULT 'dark',
                reader_theme TEXT NOT NULL DEFAULT 'dark',
                font_size REAL NOT NULL DEFAULT 18.0,
                auto_scroll_enabled INTEGER NOT NULL DEFAULT 1,
                ai_analysis_enabled INTEGER NOT NULL DEFAULT 0,
                ai_consent_accepted INTEGER NOT NULL DEFAULT 0,
                updated_at TEXT NOT NULL
              )
            ''');
          },
        ),
      );

      final String iso = baseTime.toIso8601String();
      await v1Db.insert('books', <String, Object?>{
        'id': 'legacy-book-1',
        'title': 'Legacy Archive',
        'author': 'Old User',
        'source_uri': 'content://legacy/book.pdf',
        'local_path': '/vault/books/legacy-book-1.pdf',
        'file_name': 'book.pdf',
        'file_size': 4096,
        'page_count': 20,
        'segment_count': 1,
        'import_status': 'ready',
        'created_at': iso,
        'updated_at': iso,
      });
      await v1Db.insert('user_settings', <String, Object?>{
        'id': 1,
        'adaptive_pacing_enabled': 0,
        'base_rate': 1.25,
        'selected_voice': 'id-id-x-dfz-local',
        'pitch': 0.95,
        'app_theme': 'light',
        'reader_theme': 'sepia',
        'font_size': 21.0,
        'auto_scroll_enabled': 0,
        'ai_analysis_enabled': 1,
        'ai_consent_accepted': 1,
        'updated_at': iso,
      });
      await v1Db.close();

      // 2. Re-open with AppDatabase (v5) to trigger onUpgrade v1 -> v5.
      migratedAppDb = AppDatabase(
        databaseFactory: databaseFactoryFfi,
        databasePath: dbPath,
      );
      final Database rawMigrated = await migratedAppDb.database;
      final List<Map<String, Object?>> versionRows = await rawMigrated.rawQuery(
        'PRAGMA user_version',
      );
      expect(versionRows.single.values.first, 5);

      // 3. Assert legacy book and customized settings survive intact with new defaults.
      final Book? preservedBook = await BookDao(migratedAppDb).getBookById(
        'legacy-book-1',
      );
      expect(preservedBook, isNotNull);
      expect(preservedBook!.title, 'Legacy Archive');
      expect(preservedBook.pageCount, 20);

      final SettingsDao migratedSettingsDao = SettingsDao(migratedAppDb);
      final UserSettings migratedSettings = await migratedSettingsDao.getSettings();
      expect(migratedSettings.adaptivePacingEnabled, isFalse);
      expect(migratedSettings.baseRate, closeTo(1.25, 0.0001));
      expect(migratedSettings.selectedVoice, 'id-id-x-dfz-local');
      expect(migratedSettings.appTheme, AppThemeMode.light);
      expect(migratedSettings.readerTheme, ReaderThemeMode.sepia);
      expect(migratedSettings.fontSize, closeTo(21.0, 0.0001));
      expect(migratedSettings.aiAnalysisEnabled, isTrue);
      expect(migratedSettings.aiConsentAccepted, isTrue);
      expect(migratedSettings.useGeminiTts, isFalse);
      expect(migratedSettings.geminiVoiceName, 'Aoede');
      expect(migratedSettings.readFootnotesAloud, isTrue);
      expect(migratedSettings.naturalOfflineProsody, isTrue);

      // 4. Verify new v2/v3/v4 columns are writable after migration.
      await migratedSettingsDao.saveSettings(
        migratedSettings.copyWith(
          useGeminiTts: true,
          geminiVoiceName: 'Kore',
          readFootnotesAloud: false,
          naturalOfflineProsody: false,
        ),
      );
      final UserSettings postSave = await migratedSettingsDao.getSettings();
      expect(postSave.useGeminiTts, isTrue);
      expect(postSave.geminiVoiceName, 'Kore');
      expect(postSave.readFootnotesAloud, isFalse);
      expect(postSave.naturalOfflineProsody, isFalse);
    } finally {
      await migratedAppDb?.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  test('migrates existing schema v2 database to v3 preserving books, segments, and settings', () async {
    final Directory tempDir = await Directory.systemTemp.createTemp(
      'narra_v2_migration_test_',
    );
    final String dbPath = p.join(tempDir.path, 'narra_v2.db');
    AppDatabase? migratedAppDb;

    try {
      final Database v2Db = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 2,
          singleInstance: false,
          onConfigure: (Database db) async {
            await db.execute('PRAGMA foreign_keys = ON');
          },
          onCreate: (Database db, int version) async {
            await db.execute('''
              CREATE TABLE books (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                author TEXT,
                source_uri TEXT NOT NULL,
                local_path TEXT NOT NULL,
                file_name TEXT NOT NULL,
                file_size INTEGER NOT NULL,
                page_count INTEGER NOT NULL DEFAULT 0,
                segment_count INTEGER NOT NULL DEFAULT 0,
                cover_path TEXT,
                import_status TEXT NOT NULL DEFAULT 'pending',
                error_message TEXT,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE reading_progress (
                id TEXT PRIMARY KEY,
                book_id TEXT NOT NULL UNIQUE,
                current_page INTEGER NOT NULL DEFAULT 1,
                current_segment_id TEXT,
                current_segment_index INTEGER NOT NULL DEFAULT 0,
                progress_percent REAL NOT NULL DEFAULT 0.0,
                last_opened_at TEXT NOT NULL,
                updated_at TEXT NOT NULL,
                FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE text_segments (
                id TEXT PRIMARY KEY,
                book_id TEXT NOT NULL,
                sequence_no INTEGER NOT NULL,
                page_number INTEGER,
                paragraph_index INTEGER NOT NULL,
                content TEXT NOT NULL,
                char_count INTEGER NOT NULL,
                start_offset INTEGER,
                end_offset INTEGER,
                created_at TEXT NOT NULL,
                FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE narration_metadata (
                id TEXT PRIMARY KEY,
                segment_id TEXT NOT NULL UNIQUE,
                mood TEXT NOT NULL DEFAULT 'unknown',
                intensity REAL NOT NULL DEFAULT 0.25,
                rate_multiplier REAL NOT NULL DEFAULT 1.0,
                pitch_adjustment REAL,
                pause_after_ms INTEGER NOT NULL DEFAULT 300,
                source TEXT NOT NULL DEFAULT 'fallback',
                confidence REAL,
                analysis_version TEXT NOT NULL DEFAULT 'rule-v1',
                updated_at TEXT NOT NULL,
                FOREIGN KEY (segment_id) REFERENCES text_segments(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE bookmarks (
                id TEXT PRIMARY KEY,
                book_id TEXT NOT NULL,
                segment_id TEXT NOT NULL,
                page_number INTEGER NOT NULL,
                label TEXT,
                excerpt TEXT,
                created_at TEXT NOT NULL,
                FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE,
                FOREIGN KEY (segment_id) REFERENCES text_segments(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE user_settings (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                adaptive_pacing_enabled INTEGER NOT NULL DEFAULT 1,
                base_rate REAL NOT NULL DEFAULT 1.0,
                selected_voice TEXT,
                pitch REAL NOT NULL DEFAULT 1.0,
                app_theme TEXT NOT NULL DEFAULT 'dark',
                reader_theme TEXT NOT NULL DEFAULT 'dark',
                font_size REAL NOT NULL DEFAULT 18.0,
                auto_scroll_enabled INTEGER NOT NULL DEFAULT 1,
                ai_analysis_enabled INTEGER NOT NULL DEFAULT 0,
                ai_consent_accepted INTEGER NOT NULL DEFAULT 0,
                use_gemini_tts INTEGER NOT NULL DEFAULT 0,
                gemini_voice_name TEXT NOT NULL DEFAULT 'Aoede',
                updated_at TEXT NOT NULL
              )
            ''');
          },
        ),
      );

      final String iso = baseTime.toIso8601String();
      await v2Db.insert('books', <String, Object?>{
        'id': 'v2-book-1',
        'title': 'Sisi Tergelap Surga',
        'author': 'Brian Khrisna',
        'source_uri': 'content://v2/sisi.pdf',
        'local_path': '/vault/books/v2-book-1.pdf',
        'file_name': 'sisi.pdf',
        'file_size': 8192,
        'page_count': 308,
        'segment_count': 1,
        'import_status': 'ready',
        'created_at': iso,
        'updated_at': iso,
      });
      await v2Db.insert('text_segments', <String, Object?>{
        'id': 'v2-seg-1',
        'book_id': 'v2-book-1',
        'sequence_no': 0,
        'page_number': 1,
        'paragraph_index': 0,
        'content': 'Paragraf lama dari schema v2.',
        'char_count': 29,
        'start_offset': 0,
        'end_offset': 29,
        'created_at': iso,
      });
      await v2Db.insert('user_settings', <String, Object?>{
        'id': 1,
        'adaptive_pacing_enabled': 1,
        'base_rate': 1.15,
        'selected_voice': null,
        'pitch': 1.0,
        'app_theme': 'dark',
        'reader_theme': 'sepia',
        'font_size': 19.0,
        'auto_scroll_enabled': 1,
        'ai_analysis_enabled': 1,
        'ai_consent_accepted': 1,
        'use_gemini_tts': 1,
        'gemini_voice_name': 'Fenrir',
        'updated_at': iso,
      });
      await v2Db.close();

      migratedAppDb = AppDatabase(
        databaseFactory: databaseFactoryFfi,
        databasePath: dbPath,
      );
      final Database rawMigrated = await migratedAppDb.database;
      final List<Map<String, Object?>> versionRows = await rawMigrated.rawQuery(
        'PRAGMA user_version',
      );
      expect(versionRows.single.values.first, 5);

      // Existing segments default cleanly to SegmentType.body
      final SegmentDao migratedSegDao = SegmentDao(migratedAppDb);
      final List<TextSegment> segs = await migratedSegDao.getSegmentsForBook('v2-book-1');
      expect(segs.length, 1);
      expect(segs.single.content, 'Paragraf lama dari schema v2.');
      expect(segs.single.segmentType, SegmentType.body);

      // New footnote segments can be inserted and read back properly
      await migratedSegDao.insertSegmentsBatch(<TextSegment>[
        TextSegment(
          id: 'v2-seg-fn',
          bookId: 'v2-book-1',
          sequenceNo: 1,
          pageNumber: 1,
          paragraphIndex: 1,
          content: '¹ Sudah makan? (Bahasa Sunda)',
          charCount: 29,
          segmentType: SegmentType.footnote,
          createdAt: baseTime,
        ),
      ]);
      final TextSegment? fn = await migratedSegDao.getSegmentById('v2-seg-fn');
      expect(fn?.segmentType, SegmentType.footnote);

      // Existing settings survive with readFootnotesAloud & naturalOfflineProsody defaulted to true
      final SettingsDao migratedSettingsDao = SettingsDao(migratedAppDb);
      final UserSettings migratedSettings = await migratedSettingsDao.getSettings();
      expect(migratedSettings.useGeminiTts, isTrue);
      expect(migratedSettings.geminiVoiceName, 'Fenrir');
      expect(migratedSettings.baseRate, closeTo(1.15, 0.0001));
      expect(migratedSettings.readFootnotesAloud, isTrue);
      expect(migratedSettings.naturalOfflineProsody, isTrue);
    } finally {
      await migratedAppDb?.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  test('migrates existing schema v3 database to v4 preserving legacy rows and defaulting naturalOfflineProsody to true', () async {
    final Directory tempDir = await Directory.systemTemp.createTemp(
      'narra_v3_migration_test_',
    );
    final String dbPath = p.join(tempDir.path, 'narra_v3.db');
    AppDatabase? migratedAppDb;

    try {
      final Database v3Db = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 3,
          singleInstance: false,
          onConfigure: (Database db) async {
            await db.execute('PRAGMA foreign_keys = ON');
          },
          onCreate: (Database db, int version) async {
            await db.execute('''
              CREATE TABLE books (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                author TEXT,
                source_uri TEXT NOT NULL,
                local_path TEXT NOT NULL,
                file_name TEXT NOT NULL,
                file_size INTEGER NOT NULL,
                page_count INTEGER NOT NULL DEFAULT 0,
                segment_count INTEGER NOT NULL DEFAULT 0,
                cover_path TEXT,
                import_status TEXT NOT NULL DEFAULT 'pending',
                error_message TEXT,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE reading_progress (
                id TEXT PRIMARY KEY,
                book_id TEXT NOT NULL UNIQUE,
                current_page INTEGER NOT NULL DEFAULT 1,
                current_segment_id TEXT,
                current_segment_index INTEGER NOT NULL DEFAULT 0,
                progress_percent REAL NOT NULL DEFAULT 0.0,
                last_opened_at TEXT NOT NULL,
                updated_at TEXT NOT NULL,
                FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE text_segments (
                id TEXT PRIMARY KEY,
                book_id TEXT NOT NULL,
                sequence_no INTEGER NOT NULL,
                page_number INTEGER,
                paragraph_index INTEGER NOT NULL,
                content TEXT NOT NULL,
                char_count INTEGER NOT NULL,
                start_offset INTEGER,
                end_offset INTEGER,
                segment_type TEXT NOT NULL DEFAULT 'body',
                created_at TEXT NOT NULL,
                FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE narration_metadata (
                id TEXT PRIMARY KEY,
                segment_id TEXT NOT NULL UNIQUE,
                mood TEXT NOT NULL DEFAULT 'unknown',
                intensity REAL NOT NULL DEFAULT 0.25,
                rate_multiplier REAL NOT NULL DEFAULT 1.0,
                pitch_adjustment REAL,
                pause_after_ms INTEGER NOT NULL DEFAULT 300,
                source TEXT NOT NULL DEFAULT 'fallback',
                confidence REAL,
                analysis_version TEXT NOT NULL DEFAULT 'rule-v1',
                updated_at TEXT NOT NULL,
                FOREIGN KEY (segment_id) REFERENCES text_segments(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE bookmarks (
                id TEXT PRIMARY KEY,
                book_id TEXT NOT NULL,
                segment_id TEXT NOT NULL,
                page_number INTEGER NOT NULL,
                label TEXT,
                excerpt TEXT,
                created_at TEXT NOT NULL,
                FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE,
                FOREIGN KEY (segment_id) REFERENCES text_segments(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE user_settings (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                adaptive_pacing_enabled INTEGER NOT NULL DEFAULT 1,
                base_rate REAL NOT NULL DEFAULT 1.0,
                selected_voice TEXT,
                pitch REAL NOT NULL DEFAULT 1.0,
                app_theme TEXT NOT NULL DEFAULT 'dark',
                reader_theme TEXT NOT NULL DEFAULT 'dark',
                font_size REAL NOT NULL DEFAULT 18.0,
                auto_scroll_enabled INTEGER NOT NULL DEFAULT 1,
                ai_analysis_enabled INTEGER NOT NULL DEFAULT 0,
                ai_consent_accepted INTEGER NOT NULL DEFAULT 0,
                use_gemini_tts INTEGER NOT NULL DEFAULT 0,
                gemini_voice_name TEXT NOT NULL DEFAULT 'Aoede',
                read_footnotes_aloud INTEGER NOT NULL DEFAULT 1,
                updated_at TEXT NOT NULL
              )
            ''');
          },
        ),
      );

      final String iso = baseTime.toIso8601String();
      await v3Db.insert('books', <String, Object?>{
        'id': 'v3-book-1',
        'title': 'A Game of Thrones (ID)',
        'author': 'George R. R. Martin',
        'source_uri': 'content://v3/got.pdf',
        'local_path': '/vault/books/v3-book-1.pdf',
        'file_name': 'got.pdf',
        'file_size': 16384,
        'page_count': 964,
        'segment_count': 2,
        'import_status': 'ready',
        'created_at': iso,
        'updated_at': iso,
      });
      await v3Db.insert('text_segments', <String, Object?>{
        'id': 'v3-seg-body',
        'book_id': 'v3-book-1',
        'sequence_no': 0,
        'page_number': 5,
        'paragraph_index': 0,
        'content': '“Kita harus kembali,” Gared mendesak.',
        'char_count': 36,
        'start_offset': 0,
        'end_offset': 36,
        'segment_type': 'body',
        'created_at': iso,
      });
      await v3Db.insert('text_segments', <String, Object?>{
        'id': 'v3-seg-fn',
        'book_id': 'v3-book-1',
        'sequence_no': 1,
        'page_number': 5,
        'paragraph_index': 1,
        'content': '¹ Catatan penerjemah.',
        'char_count': 21,
        'start_offset': 0,
        'end_offset': 21,
        'segment_type': 'footnote',
        'created_at': iso,
      });
      await v3Db.insert('user_settings', <String, Object?>{
        'id': 1,
        'adaptive_pacing_enabled': 1,
        'base_rate': 1.05,
        'selected_voice': 'id-id-x-idc-local',
        'pitch': 0.98,
        'app_theme': 'dark',
        'reader_theme': 'dark',
        'font_size': 20.0,
        'auto_scroll_enabled': 1,
        'ai_analysis_enabled': 0,
        'ai_consent_accepted': 1,
        'use_gemini_tts': 1,
        'gemini_voice_name': 'Zephyr',
        'read_footnotes_aloud': 0,
        'updated_at': iso,
      });
      await v3Db.close();

      migratedAppDb = AppDatabase(
        databaseFactory: databaseFactoryFfi,
        databasePath: dbPath,
      );
      final Database rawMigrated = await migratedAppDb.database;
      final List<Map<String, Object?>> versionRows = await rawMigrated.rawQuery(
        'PRAGMA user_version',
      );
      expect(versionRows.single.values.first, 5);

      final Book? preservedBook = await BookDao(migratedAppDb).getBookById(
        'v3-book-1',
      );
      expect(preservedBook?.title, 'A Game of Thrones (ID)');
      expect(preservedBook?.pageCount, 964);

      final List<TextSegment> preservedSegments =
          await SegmentDao(migratedAppDb).getSegmentsForBook('v3-book-1');
      expect(preservedSegments.length, 2);
      expect(preservedSegments[0].segmentType, SegmentType.body);
      expect(preservedSegments[1].segmentType, SegmentType.footnote);

      final SettingsDao migratedSettingsDao = SettingsDao(migratedAppDb);
      final UserSettings migratedSettings = await migratedSettingsDao.getSettings();
      expect(migratedSettings.baseRate, closeTo(1.05, 0.0001));
      expect(migratedSettings.selectedVoice, 'id-id-x-idc-local');
      expect(migratedSettings.useGeminiTts, isTrue);
      expect(migratedSettings.geminiVoiceName, 'Zephyr');
      expect(migratedSettings.readFootnotesAloud, isFalse);
      expect(migratedSettings.naturalOfflineProsody, isTrue);

      await migratedSettingsDao.saveSettings(
        migratedSettings.copyWith(naturalOfflineProsody: false),
      );
      final UserSettings updatedSettings = await migratedSettingsDao.getSettings();
      expect(updatedSettings.naturalOfflineProsody, isFalse);
    } finally {
      await migratedAppDb?.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  test('migrates schema v4 to v5 with deterministic OCR backfill and idempotency', () async {
    final Directory tempDir = await Directory.systemTemp.createTemp(
      'narra_v4_migration_test_',
    );
    final String dbPath = p.join(tempDir.path, 'narra_v4.db');
    AppDatabase? migratedAppDb;

    try {
      final Database v4Db = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 4,
          singleInstance: false,
          onConfigure: (Database db) async {
            await db.execute('PRAGMA foreign_keys = ON');
          },
          onCreate: (Database db, int version) async {
            await db.execute('''
              CREATE TABLE books (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                author TEXT,
                source_uri TEXT NOT NULL,
                local_path TEXT NOT NULL,
                file_name TEXT NOT NULL,
                file_size INTEGER NOT NULL,
                page_count INTEGER NOT NULL DEFAULT 0,
                segment_count INTEGER NOT NULL DEFAULT 0,
                cover_path TEXT,
                import_status TEXT NOT NULL DEFAULT 'pending',
                error_message TEXT,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE reading_progress (
                id TEXT PRIMARY KEY,
                book_id TEXT NOT NULL UNIQUE,
                current_page INTEGER NOT NULL DEFAULT 1,
                current_segment_id TEXT,
                current_segment_index INTEGER NOT NULL DEFAULT 0,
                progress_percent REAL NOT NULL DEFAULT 0.0,
                last_opened_at TEXT NOT NULL,
                updated_at TEXT NOT NULL,
                FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE text_segments (
                id TEXT PRIMARY KEY,
                book_id TEXT NOT NULL,
                sequence_no INTEGER NOT NULL,
                page_number INTEGER,
                paragraph_index INTEGER NOT NULL,
                content TEXT NOT NULL,
                char_count INTEGER NOT NULL,
                start_offset INTEGER,
                end_offset INTEGER,
                segment_type TEXT NOT NULL DEFAULT 'body',
                created_at TEXT NOT NULL,
                FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE narration_metadata (
                id TEXT PRIMARY KEY,
                segment_id TEXT NOT NULL UNIQUE,
                mood TEXT NOT NULL DEFAULT 'unknown',
                intensity REAL NOT NULL DEFAULT 0.25,
                rate_multiplier REAL NOT NULL DEFAULT 1.0,
                pitch_adjustment REAL,
                pause_after_ms INTEGER NOT NULL DEFAULT 300,
                source TEXT NOT NULL DEFAULT 'fallback',
                confidence REAL,
                analysis_version TEXT NOT NULL DEFAULT 'rule-v1',
                updated_at TEXT NOT NULL,
                FOREIGN KEY (segment_id) REFERENCES text_segments(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE bookmarks (
                id TEXT PRIMARY KEY,
                book_id TEXT NOT NULL,
                segment_id TEXT NOT NULL,
                page_number INTEGER NOT NULL,
                label TEXT,
                excerpt TEXT,
                created_at TEXT NOT NULL,
                FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE,
                FOREIGN KEY (segment_id) REFERENCES text_segments(id) ON DELETE CASCADE
              )
            ''');
            await db.execute('''
              CREATE TABLE user_settings (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                adaptive_pacing_enabled INTEGER NOT NULL DEFAULT 1,
                base_rate REAL NOT NULL DEFAULT 1.0,
                selected_voice TEXT,
                pitch REAL NOT NULL DEFAULT 1.0,
                app_theme TEXT NOT NULL DEFAULT 'dark',
                reader_theme TEXT NOT NULL DEFAULT 'dark',
                font_size REAL NOT NULL DEFAULT 18.0,
                auto_scroll_enabled INTEGER NOT NULL DEFAULT 1,
                ai_analysis_enabled INTEGER NOT NULL DEFAULT 0,
                ai_consent_accepted INTEGER NOT NULL DEFAULT 0,
                use_gemini_tts INTEGER NOT NULL DEFAULT 0,
                gemini_voice_name TEXT NOT NULL DEFAULT 'Aoede',
                read_footnotes_aloud INTEGER NOT NULL DEFAULT 1,
                natural_offline_prosody INTEGER NOT NULL DEFAULT 1,
                updated_at TEXT NOT NULL
              )
            ''');
          },
        ),
      );

      final String iso = baseTime.toIso8601String();
      // Case 1: Image-only scan (segment_count = 0)
      await v4Db.insert('books', <String, Object?>{
        'id': 'v4-scan-unstarted',
        'title': 'Unscanned Novel',
        'source_uri': 'content://v4/scan.pdf',
        'local_path': '/vault/scan.pdf',
        'file_name': 'scan.pdf',
        'file_size': 1024,
        'page_count': 308,
        'segment_count': 0,
        'import_status': 'ready',
        'created_at': iso,
        'updated_at': iso,
      });

      // Case 2: Partially OCR'd scan (segment_count > 0, MAX(page_number) = 25 < 308)
      await v4Db.insert('books', <String, Object?>{
        'id': 'v4-scan-partial',
        'title': 'Partially Scanned Novel',
        'source_uri': 'content://v4/partial.pdf',
        'local_path': '/vault/partial.pdf',
        'file_name': 'partial.pdf',
        'file_size': 2048,
        'page_count': 308,
        'segment_count': 2,
        'import_status': 'ready',
        'created_at': iso,
        'updated_at': iso,
      });
      await v4Db.insert('text_segments', <String, Object?>{
        'id': 'p-seg-1',
        'book_id': 'v4-scan-partial',
        'sequence_no': 0,
        'page_number': 1,
        'paragraph_index': 0,
        'content': 'Page 1 content.',
        'char_count': 15,
        'segment_type': 'body',
        'created_at': iso,
      });
      await v4Db.insert('text_segments', <String, Object?>{
        'id': 'p-seg-2',
        'book_id': 'v4-scan-partial',
        'sequence_no': 1,
        'page_number': 25,
        'paragraph_index': 0,
        'content': 'Page 25 content.',
        'char_count': 16,
        'segment_type': 'body',
        'created_at': iso,
      });

      // Case 3: Normal text PDF (MAX(page_number) == page_count)
      await v4Db.insert('books', <String, Object?>{
        'id': 'v4-text-complete',
        'title': 'Text Novel',
        'source_uri': 'content://v4/text.pdf',
        'local_path': '/vault/text.pdf',
        'file_name': 'text.pdf',
        'file_size': 4096,
        'page_count': 12,
        'segment_count': 1,
        'import_status': 'ready',
        'created_at': iso,
        'updated_at': iso,
      });
      await v4Db.insert('text_segments', <String, Object?>{
        'id': 't-seg-1',
        'book_id': 'v4-text-complete',
        'sequence_no': 0,
        'page_number': 12,
        'paragraph_index': 0,
        'content': 'Final page content.',
        'char_count': 19,
        'segment_type': 'body',
        'created_at': iso,
      });

      // Case 4: Normal text PDF with segment_count > 0 but no page rows (COALESCE -> page_count)
      await v4Db.insert('books', <String, Object?>{
        'id': 'v4-text-no-rows',
        'title': 'Legacy Text Book',
        'source_uri': 'content://v4/legacy.pdf',
        'local_path': '/vault/legacy.pdf',
        'file_name': 'legacy.pdf',
        'file_size': 4096,
        'page_count': 15,
        'segment_count': 1,
        'import_status': 'ready',
        'created_at': iso,
        'updated_at': iso,
      });
      await v4Db.close();

      migratedAppDb = AppDatabase(
        databaseFactory: databaseFactoryFfi,
        databasePath: dbPath,
      );
      final Database rawMigrated = await migratedAppDb.database;
      final List<Map<String, Object?>> versionRows = await rawMigrated.rawQuery(
        'PRAGMA user_version',
      );
      expect(versionRows.single.values.first, 5);

      final BookDao migratedBookDao = BookDao(migratedAppDb);

      final Book unstarted = (await migratedBookDao.getBookById('v4-scan-unstarted'))!;
      expect(unstarted.isScannedPdf, isTrue);
      expect(unstarted.ocrCompletedPages, 0);
      expect(unstarted.isOcrNotStarted, isTrue);
      expect(unstarted.canResumeOcr, isTrue);

      final Book partial = (await migratedBookDao.getBookById('v4-scan-partial'))!;
      expect(partial.isScannedPdf, isTrue);
      expect(partial.ocrCompletedPages, 25);
      expect(partial.isOcrPartial, isTrue);
      expect(partial.ocrProgressPercent, 8);
      expect(partial.canResumeOcr, isTrue);

      final Book completeText = (await migratedBookDao.getBookById('v4-text-complete'))!;
      expect(completeText.isScannedPdf, isFalse);
      expect(completeText.ocrCompletedPages, 12);
      expect(completeText.isEffectiveScan, isFalse);
      expect(completeText.canResumeOcr, isFalse);

      final Book legacyText = (await migratedBookDao.getBookById('v4-text-no-rows'))!;
      expect(legacyText.isScannedPdf, isFalse);
      expect(legacyText.ocrCompletedPages, 15);
      expect(legacyText.isEffectiveScan, isFalse);

      // Verify idempotency: if columns already exist and version is bumped back to 4,
      // re-running upgrade must NOT overwrite manually set OCR state.
      await migratedBookDao.updateOcrProgress(
        bookId: 'v4-text-complete',
        ocrCompletedPages: 12,
        segmentCount: 1,
        isScannedPdf: true,
      );
      await rawMigrated.execute('PRAGMA user_version = 4');
      await migratedAppDb.close();

      migratedAppDb = AppDatabase(
        databaseFactory: databaseFactoryFfi,
        databasePath: dbPath,
      );
      await migratedAppDb.database;
      final Book rechecked = (await BookDao(migratedAppDb).getBookById(
        'v4-text-complete',
      ))!;
      expect(rechecked.isScannedPdf, isTrue);
      expect(rechecked.ocrCompletedPages, 12);
    } finally {
      await migratedAppDb?.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  test('BookDao.updateOcrProgress and SegmentDao.appendOcrBatchAtomic append contiguously while preserving bookmarks', () async {
    final Book scanBook = makeBook(id: 'book-ocr-atomic').copyWith(
      pageCount: 10,
      segmentCount: 0,
      isScannedPdf: true,
      ocrCompletedPages: 0,
    );
    await bookDao.insertBook(scanBook);

    expect(await segmentDao.getNextSequenceNo(scanBook.id), 0);

    // Batch 1: pages 1..5 with 2 segments
    final List<TextSegment> batch1 = <TextSegment>[
      TextSegment(
        id: 'ocr-b1-s0',
        bookId: scanBook.id,
        sequenceNo: 0,
        pageNumber: 1,
        paragraphIndex: 0,
        content: 'Paragraf pertama dari batch satu.',
        charCount: 33,
        createdAt: baseTime,
      ),
      TextSegment(
        id: 'ocr-b1-s1',
        bookId: scanBook.id,
        sequenceNo: 1,
        pageNumber: 5,
        paragraphIndex: 0,
        content: 'Paragraf kedua dari halaman lima.',
        charCount: 33,
        createdAt: baseTime,
      ),
    ];

    final ({int totalSegmentCount, int ocrCompletedPages}) res1 =
        await segmentDao.appendOcrBatchAtomic(
          bookId: scanBook.id,
          newSegments: batch1,
          ocrCompletedPages: 5,
          totalPageCount: 10,
          updatedAt: baseTime.add(const Duration(minutes: 1)),
        );
    expect(res1.totalSegmentCount, 2);
    expect(res1.ocrCompletedPages, 5);
    expect(await segmentDao.getNextSequenceNo(scanBook.id), 2);

    // Add a user bookmark and narration metadata on batch 1 segment 0
    final Bookmark userBookmark = Bookmark(
      id: 'bm-keep-1',
      bookId: scanBook.id,
      segmentId: 'ocr-b1-s0',
      pageNumber: 1,
      label: 'Kutipan favorit',
      excerpt: 'Paragraf pertama dari batch satu.',
      createdAt: baseTime.add(const Duration(minutes: 2)),
    );
    await bookmarkDao.insertBookmark(userBookmark);

    // Batch 2: blank pages 6..8 (no new segments, advances ocrCompletedPages)
    final ({int totalSegmentCount, int ocrCompletedPages}) res2 =
        await segmentDao.appendOcrBatchAtomic(
          bookId: scanBook.id,
          newSegments: const <TextSegment>[],
          ocrCompletedPages: 8,
          totalPageCount: 10,
          updatedAt: baseTime.add(const Duration(minutes: 3)),
        );
    expect(res2.totalSegmentCount, 2);
    expect(res2.ocrCompletedPages, 8);
    expect(await segmentDao.getNextSequenceNo(scanBook.id), 2);

    // Batch 3: pages 9..10 with 1 segment continuing at sequenceNo = 2
    final ({int totalSegmentCount, int ocrCompletedPages}) res3 =
        await segmentDao.appendOcrBatchAtomic(
          bookId: scanBook.id,
          newSegments: <TextSegment>[
            TextSegment(
              id: 'ocr-b3-s2',
              bookId: scanBook.id,
              sequenceNo: 2,
              pageNumber: 10,
              paragraphIndex: 0,
              content: 'Paragraf terakhir di halaman sepuluh.',
              charCount: 37,
              createdAt: baseTime.add(const Duration(minutes: 4)),
            ),
          ],
          ocrCompletedPages: 10,
          totalPageCount: 10,
          updatedAt: baseTime.add(const Duration(minutes: 4)),
        );
    expect(res3.totalSegmentCount, 3);
    expect(res3.ocrCompletedPages, 10);
    expect(await segmentDao.getNextSequenceNo(scanBook.id), 3);

    // Existing bookmark on batch 1 MUST remain 100% intact!
    final List<Bookmark> bookmarks = await bookmarkDao.getBookmarksForBook(
      scanBook.id,
    );
    expect(bookmarks, <Bookmark>[userBookmark]);

    final Book completedBook = (await bookDao.getBookById(scanBook.id))!;
    expect(completedBook.isScannedPdf, isTrue);
    expect(completedBook.ocrCompletedPages, 10);
    expect(completedBook.segmentCount, 3);
    expect(completedBook.isOcrComplete, isTrue);
    expect(completedBook.ocrProgressPercent, 100);
    expect(completedBook.canResumeOcr, isFalse);

    // BookDao.updateOcrProgress updates fields directly
    await bookDao.updateOcrProgress(
      bookId: scanBook.id,
      ocrCompletedPages: 6,
      segmentCount: 3,
      pageCount: 12,
      isScannedPdf: true,
      updatedAt: baseTime.add(const Duration(minutes: 5)),
    );
    final Book adjusted = (await bookDao.getBookById(scanBook.id))!;
    expect(adjusted.ocrCompletedPages, 6);
    expect(adjusted.pageCount, 12);
    expect(adjusted.ocrProgressPercent, 50);
    expect(adjusted.isOcrPartial, isTrue);

    // BookWithProgress forwards OCR getters cleanly while keeping isImageOnlyScan
    final BookWithProgress bwp = BookWithProgress(book: adjusted);
    expect(bwp.isImageOnlyScan, isFalse);
    expect(bwp.isEffectiveScan, isTrue);
    expect(bwp.isOcrPartial, isTrue);
    expect(bwp.isOcrNotStarted, isFalse);
    expect(bwp.isOcrComplete, isFalse);
    expect(bwp.canResumeOcr, isTrue);
    expect(bwp.ocrProgressPercent, 50);
  });
}
