import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/db_schema.dart';
import 'package:narra/features/reader/domain/bookmark.dart';
import 'package:sqflite/sqflite.dart' as sqflite;

/// Data access object for the `bookmarks` table.
class BookmarkDao {
  const BookmarkDao(this._appDatabase);

  final AppDatabase _appDatabase;

  Future<void> insertBookmark(Bookmark bookmark) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      await db.insert(
        DbSchema.tableBookmarks,
        _toRow(bookmark),
        conflictAlgorithm: sqflite.ConflictAlgorithm.replace,
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to save bookmark ${bookmark.id}.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<Bookmark?> getBookmarkById(String id) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableBookmarks,
        where: '${DbSchema.colId} = ?',
        whereArgs: <Object?>[id],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return _fromRow(rows.first);
    } catch (e, st) {
      throw StorageException(
        'Failed to load bookmark $id.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<List<Bookmark>> getBookmarksForBook(String bookId) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableBookmarks,
        where: '${DbSchema.colBookId} = ?',
        whereArgs: <Object?>[bookId],
        orderBy: '${DbSchema.colCreatedAt} DESC',
      );
      return rows.map(_fromRow).toList(growable: false);
    } catch (e, st) {
      throw StorageException(
        'Failed to load bookmarks for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<Bookmark?> getBookmarkForSegment(String segmentId) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableBookmarks,
        where: '${DbSchema.colSegmentId} = ?',
        whereArgs: <Object?>[segmentId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return _fromRow(rows.first);
    } catch (e, st) {
      throw StorageException(
        'Failed to query bookmark for segment $segmentId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<bool> isSegmentBookmarked(String segmentId) async =>
      (await getBookmarkForSegment(segmentId)) != null;

  Future<int> deleteBookmark(String id) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      return await db.delete(
        DbSchema.tableBookmarks,
        where: '${DbSchema.colId} = ?',
        whereArgs: <Object?>[id],
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to delete bookmark $id.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<int> deleteBookmarksForBook(String bookId) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      return await db.delete(
        DbSchema.tableBookmarks,
        where: '${DbSchema.colBookId} = ?',
        whereArgs: <Object?>[bookId],
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to delete bookmarks for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Map<String, Object?> _toRow(Bookmark bookmark) => <String, Object?>{
    DbSchema.colId: bookmark.id,
    DbSchema.colBookId: bookmark.bookId,
    DbSchema.colSegmentId: bookmark.segmentId,
    DbSchema.colPageNumber: bookmark.pageNumber,
    DbSchema.colLabel: bookmark.label,
    DbSchema.colExcerpt: bookmark.excerpt,
    DbSchema.colCreatedAt: DbSchema.formatTimestamp(bookmark.createdAt),
  };

  Bookmark _fromRow(Map<String, Object?> row) => Bookmark(
    id: row[DbSchema.colId]! as String,
    bookId: row[DbSchema.colBookId]! as String,
    segmentId: row[DbSchema.colSegmentId]! as String,
    pageNumber: row[DbSchema.colPageNumber]! as int,
    label: row[DbSchema.colLabel] as String?,
    excerpt: row[DbSchema.colExcerpt] as String?,
    createdAt: DbSchema.parseTimestamp(row[DbSchema.colCreatedAt]! as String),
  );
}
