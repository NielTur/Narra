import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/db_schema.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';
import 'package:sqflite/sqflite.dart' as sqflite;

/// Data access object for the `reading_progress` table (`UNIQUE(book_id)`).
class ProgressDao {
  const ProgressDao(this._appDatabase);

  final AppDatabase _appDatabase;

  /// Inserts or updates the reading progress for `progress.bookId` using
  /// SQLite `ON CONFLICT(book_id) DO UPDATE`.
  Future<void> upsertProgress(ReadingProgress progress) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      await db.rawInsert(
        '''
        INSERT INTO ${DbSchema.tableReadingProgress} (
          ${DbSchema.colId},
          ${DbSchema.colBookId},
          ${DbSchema.colCurrentPage},
          ${DbSchema.colCurrentSegmentId},
          ${DbSchema.colCurrentSegmentIndex},
          ${DbSchema.colProgressPercent},
          ${DbSchema.colLastOpenedAt},
          ${DbSchema.colUpdatedAt}
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(${DbSchema.colBookId}) DO UPDATE SET
          ${DbSchema.colCurrentPage} = excluded.${DbSchema.colCurrentPage},
          ${DbSchema.colCurrentSegmentId} = excluded.${DbSchema.colCurrentSegmentId},
          ${DbSchema.colCurrentSegmentIndex} = excluded.${DbSchema.colCurrentSegmentIndex},
          ${DbSchema.colProgressPercent} = excluded.${DbSchema.colProgressPercent},
          ${DbSchema.colLastOpenedAt} = excluded.${DbSchema.colLastOpenedAt},
          ${DbSchema.colUpdatedAt} = excluded.${DbSchema.colUpdatedAt}
        ''',
        <Object?>[
          progress.id,
          progress.bookId,
          progress.currentPage,
          progress.currentSegmentId,
          progress.currentSegmentIndex,
          progress.progressPercent.clamp(0.0, 1.0).toDouble(),
          DbSchema.formatTimestamp(progress.lastOpenedAt),
          DbSchema.formatTimestamp(progress.updatedAt),
        ],
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to save reading progress for book ${progress.bookId}.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<ReadingProgress?> getProgressForBook(String bookId) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableReadingProgress,
        where: '${DbSchema.colBookId} = ?',
        whereArgs: <Object?>[bookId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return _fromRow(rows.first);
    } catch (e, st) {
      throw StorageException(
        'Failed to load reading progress for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<ReadingProgress?> getMostRecentlyOpened() async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableReadingProgress,
        orderBy: '${DbSchema.colLastOpenedAt} DESC',
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return _fromRow(rows.first);
    } catch (e, st) {
      throw StorageException(
        'Failed to load most recently opened book progress.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<List<ReadingProgress>> getAllProgress() async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableReadingProgress,
        orderBy: '${DbSchema.colLastOpenedAt} DESC',
      );
      return rows.map(_fromRow).toList(growable: false);
    } catch (e, st) {
      throw StorageException(
        'Failed to load reading progress list.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<Map<String, ReadingProgress>> getAllProgressByBookId() async {
    final List<ReadingProgress> list = await getAllProgress();
    return <String, ReadingProgress>{
      for (final ReadingProgress p in list) p.bookId: p,
    };
  }

  Future<int> deleteProgressForBook(String bookId) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      return await db.delete(
        DbSchema.tableReadingProgress,
        where: '${DbSchema.colBookId} = ?',
        whereArgs: <Object?>[bookId],
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to delete reading progress for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  ReadingProgress _fromRow(Map<String, Object?> row) => ReadingProgress(
    id: row[DbSchema.colId]! as String,
    bookId: row[DbSchema.colBookId]! as String,
    currentPage: row[DbSchema.colCurrentPage]! as int,
    currentSegmentId: row[DbSchema.colCurrentSegmentId] as String?,
    currentSegmentIndex: row[DbSchema.colCurrentSegmentIndex]! as int,
    progressPercent: (row[DbSchema.colProgressPercent]! as num).toDouble(),
    lastOpenedAt: DbSchema.parseTimestamp(
      row[DbSchema.colLastOpenedAt]! as String,
    ),
    updatedAt: DbSchema.parseTimestamp(row[DbSchema.colUpdatedAt]! as String),
  );
}
