import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/database/db_schema.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;

/// Manages the local SQLite database lifecycle with strict foreign-key
/// enforcement (`PRAGMA foreign_keys = ON`) and injectable factory/path for
/// unit testing via `sqflite_common_ffi`.
class AppDatabase {
  AppDatabase({
    sqflite.DatabaseFactory? databaseFactory,
    String? databasePath,
    this.inMemory = false,
  }) : _databaseFactory = databaseFactory ?? sqflite.databaseFactory,
       _databasePathOverride = databasePath;

  final sqflite.DatabaseFactory _databaseFactory;
  final String? _databasePathOverride;
  final bool inMemory;

  sqflite.Database? _db;
  Future<sqflite.Database>? _openingFuture;

  bool get isOpen => _db != null && _db!.isOpen;

  Future<sqflite.Database> get database async {
    final sqflite.Database? existing = _db;
    if (existing != null && existing.isOpen) {
      return existing;
    }
    return _openingFuture ??= _open();
  }

  Future<sqflite.Database> _open() async {
    try {
      final String path;
      if (inMemory) {
        path = sqflite.inMemoryDatabasePath;
      } else if (_databasePathOverride != null) {
        path = _databasePathOverride;
      } else {
        final String dbDir = await _databaseFactory.getDatabasesPath();
        path = p.join(dbDir, DbSchema.databaseName);
      }

      final sqflite.Database opened = await _databaseFactory.openDatabase(
        path,
        options: sqflite.OpenDatabaseOptions(
          version: DbSchema.databaseVersion,
          singleInstance: !inMemory,
          onConfigure: _onConfigure,
          onCreate: _onCreate,
          onUpgrade: _onUpgrade,
        ),
      );
      _db = opened;
      return opened;
    } catch (e, st) {
      _openingFuture = null;
      throw StorageException(
        'Failed to open NARRA local database.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<void> _onConfigure(sqflite.Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  Future<void> _onCreate(sqflite.Database db, int version) async {
    await db.transaction((sqflite.Transaction txn) async {
      for (final String sql in DbSchema.createTableStatements) {
        await txn.execute(sql);
      }
      for (final String indexSql in DbSchema.createIndexStatements) {
        await txn.execute(indexSql);
      }
      await txn.insert(
        DbSchema.tableUserSettings,
        DbSchema.defaultSettingsSeedRow(),
        conflictAlgorithm: sqflite.ConflictAlgorithm.ignore,
      );
    });
  }

  Future<void> _onUpgrade(
    sqflite.Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await db.transaction((sqflite.Transaction txn) async {
        final List<Map<String, Object?>> columns = await txn.rawQuery(
          'PRAGMA table_info(${DbSchema.tableUserSettings})',
        );
        final Set<String> existingNames = columns
            .map((Map<String, Object?> row) => row['name'] as String?)
            .whereType<String>()
            .toSet();

        if (!existingNames.contains(DbSchema.colUseGeminiTts)) {
          await txn.execute(DbSchema.alterUserSettingsAddUseGeminiTts);
        }
        if (!existingNames.contains(DbSchema.colGeminiVoiceName)) {
          await txn.execute(DbSchema.alterUserSettingsAddGeminiVoiceName);
        }
      });
    }
    if (oldVersion < 3) {
      await db.transaction((sqflite.Transaction txn) async {
        final List<Map<String, Object?>> segmentCols = await txn.rawQuery(
          'PRAGMA table_info(${DbSchema.tableTextSegments})',
        );
        final Set<String> existingSegmentCols = segmentCols
            .map((Map<String, Object?> row) => row['name'] as String?)
            .whereType<String>()
            .toSet();
        if (!existingSegmentCols.contains(DbSchema.colSegmentType)) {
          await txn.execute(DbSchema.alterTextSegmentsAddSegmentType);
        }

        final List<Map<String, Object?>> settingsCols = await txn.rawQuery(
          'PRAGMA table_info(${DbSchema.tableUserSettings})',
        );
        final Set<String> existingSettingsCols = settingsCols
            .map((Map<String, Object?> row) => row['name'] as String?)
            .whereType<String>()
            .toSet();
        if (!existingSettingsCols.contains(DbSchema.colReadFootnotesAloud)) {
          await txn.execute(DbSchema.alterUserSettingsAddReadFootnotesAloud);
        }
      });
    }
    if (oldVersion < 4) {
      await db.transaction((sqflite.Transaction txn) async {
        final List<Map<String, Object?>> settingsCols = await txn.rawQuery(
          'PRAGMA table_info(${DbSchema.tableUserSettings})',
        );
        final Set<String> existingSettingsCols = settingsCols
            .map((Map<String, Object?> row) => row['name'] as String?)
            .whereType<String>()
            .toSet();
        if (!existingSettingsCols.contains(DbSchema.colNaturalOfflineProsody)) {
          await txn.execute(
            DbSchema.alterUserSettingsAddNaturalOfflineProsody,
          );
        }
      });
    }
    if (oldVersion < 5) {
      await db.transaction((sqflite.Transaction txn) async {
        final List<Map<String, Object?>> bookCols = await txn.rawQuery(
          'PRAGMA table_info(${DbSchema.tableBooks})',
        );
        final Set<String> existingBookCols = bookCols
            .map((Map<String, Object?> row) => row['name'] as String?)
            .whereType<String>()
            .toSet();

        bool addedIsScannedPdf = false;
        bool addedOcrCompletedPages = false;

        if (!existingBookCols.contains(DbSchema.colIsScannedPdf)) {
          await txn.execute(DbSchema.alterBooksAddIsScannedPdf);
          addedIsScannedPdf = true;
        }
        if (!existingBookCols.contains(DbSchema.colOcrCompletedPages)) {
          await txn.execute(DbSchema.alterBooksAddOcrCompletedPages);
          addedOcrCompletedPages = true;
        }

        if (addedIsScannedPdf || addedOcrCompletedPages) {
          final List<String> assignments = <String>[];
          const String maxPageSubquery =
              '(SELECT MAX(ts.${DbSchema.colPageNumber}) '
              'FROM ${DbSchema.tableTextSegments} ts '
              'WHERE ts.${DbSchema.colBookId} = ${DbSchema.tableBooks}.${DbSchema.colId})';

          if (addedIsScannedPdf) {
            assignments.add('''
              ${DbSchema.colIsScannedPdf} = CASE
                WHEN ${DbSchema.colSegmentCount} = 0 THEN 1
                WHEN ${DbSchema.colSegmentCount} > 0
                  AND ${DbSchema.colPageCount} > 0
                  AND COALESCE($maxPageSubquery, ${DbSchema.colPageCount}) < ${DbSchema.colPageCount}
                  THEN 1
                ELSE 0
              END
            ''');
          }
          if (addedOcrCompletedPages) {
            assignments.add('''
              ${DbSchema.colOcrCompletedPages} = CASE
                WHEN ${DbSchema.colSegmentCount} = 0 THEN 0
                WHEN ${DbSchema.colSegmentCount} > 0
                  AND ${DbSchema.colPageCount} > 0
                  AND COALESCE($maxPageSubquery, ${DbSchema.colPageCount}) < ${DbSchema.colPageCount}
                  THEN COALESCE($maxPageSubquery, 0)
                ELSE ${DbSchema.colPageCount}
              END
            ''');
          }

          await txn.execute(
            'UPDATE ${DbSchema.tableBooks} SET ${assignments.join(', ')}',
          );
        }
      });
    }
  }

  Future<void> close() async {
    final sqflite.Database? current = _db;
    _db = null;
    _openingFuture = null;
    if (current != null && current.isOpen) {
      await current.close();
    }
  }
}
