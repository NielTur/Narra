import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/db_schema.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:sqflite/sqflite.dart' as sqflite;

/// Data access object for the `books` table.
class BookDao {
  const BookDao(this._appDatabase);

  final AppDatabase _appDatabase;

  Future<void> insertBook(Book book) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      await db.insert(
        DbSchema.tableBooks,
        _toRow(book),
        conflictAlgorithm: sqflite.ConflictAlgorithm.replace,
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to insert book ${book.id}.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<void> updateBook(Book book) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      await db.update(
        DbSchema.tableBooks,
        _toRow(book),
        where: '${DbSchema.colId} = ?',
        whereArgs: <Object?>[book.id],
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to update book ${book.id}.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<void> updateImportStatus({
    required String bookId,
    required BookImportStatus status,
    int? pageCount,
    int? segmentCount,
    String? coverPath,
    String? errorMessage,
    bool clearErrorMessage = false,
    DateTime? updatedAt,
  }) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final Map<String, Object?> values = <String, Object?>{
        DbSchema.colImportStatus: status.storageValue,
        DbSchema.colUpdatedAt: DbSchema.formatTimestamp(
          updatedAt ?? DateTime.now(),
        ),
      };
      if (pageCount != null) values[DbSchema.colPageCount] = pageCount;
      if (segmentCount != null) values[DbSchema.colSegmentCount] = segmentCount;
      if (coverPath != null) values[DbSchema.colCoverPath] = coverPath;
      if (clearErrorMessage) {
        values[DbSchema.colErrorMessage] = null;
      } else if (errorMessage != null) {
        values[DbSchema.colErrorMessage] = errorMessage;
      }

      await db.update(
        DbSchema.tableBooks,
        values,
        where: '${DbSchema.colId} = ?',
        whereArgs: <Object?>[bookId],
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to update import status for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<void> updateOcrProgress({
    required String bookId,
    required int ocrCompletedPages,
    required int segmentCount,
    int? pageCount,
    bool isScannedPdf = true,
    DateTime? updatedAt,
  }) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final Map<String, Object?> values = <String, Object?>{
        DbSchema.colIsScannedPdf: isScannedPdf ? 1 : 0,
        DbSchema.colOcrCompletedPages: ocrCompletedPages,
        DbSchema.colSegmentCount: segmentCount,
        DbSchema.colImportStatus: BookImportStatus.ready.storageValue,
        DbSchema.colUpdatedAt: DbSchema.formatTimestamp(
          updatedAt ?? DateTime.now(),
        ),
      };
      if (pageCount != null) {
        values[DbSchema.colPageCount] = pageCount;
      }

      await db.update(
        DbSchema.tableBooks,
        values,
        where: '${DbSchema.colId} = ?',
        whereArgs: <Object?>[bookId],
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to update OCR progress for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<Book?> getBookById(String id) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableBooks,
        where: '${DbSchema.colId} = ?',
        whereArgs: <Object?>[id],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return _fromRow(rows.first);
    } catch (e, st) {
      throw StorageException(
        'Failed to load book $id.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<List<Book>> getAllBooks({BookImportStatus? status}) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableBooks,
        where: status != null ? '${DbSchema.colImportStatus} = ?' : null,
        whereArgs: status != null ? <Object?>[status.storageValue] : null,
        orderBy: '${DbSchema.colCreatedAt} DESC',
      );
      return rows.map(_fromRow).toList(growable: false);
    } catch (e, st) {
      throw StorageException(
        'Failed to load library books.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<List<Book>> getRecentlyAdded({int limit = 10}) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableBooks,
        orderBy: '${DbSchema.colCreatedAt} DESC',
        limit: limit,
      );
      return rows.map(_fromRow).toList(growable: false);
    } catch (e, st) {
      throw StorageException(
        'Failed to load recently added books.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<List<Book>> searchBooks(String query) async {
    final String trimmed = query.trim();
    if (trimmed.isEmpty) {
      return getAllBooks();
    }
    try {
      final sqflite.Database db = await _appDatabase.database;
      final String pattern = '%${trimmed.toLowerCase()}%';
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableBooks,
        where:
            'LOWER(${DbSchema.colTitle}) LIKE ? OR LOWER(COALESCE(${DbSchema.colAuthor}, \'\')) LIKE ?',
        whereArgs: <Object?>[pattern, pattern],
        orderBy: '${DbSchema.colCreatedAt} DESC',
      );
      return rows.map(_fromRow).toList(growable: false);
    } catch (e, st) {
      throw StorageException(
        'Failed to search books.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Deletes a book entry. Foreign key cascades automatically remove
  /// dependent reading progress, text segments, narration metadata, and bookmarks.
  Future<int> deleteBook(String id) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      return await db.delete(
        DbSchema.tableBooks,
        where: '${DbSchema.colId} = ?',
        whereArgs: <Object?>[id],
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to delete book $id.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<int> countBooks() async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final int? count = sqflite.Sqflite.firstIntValue(
        await db.rawQuery('SELECT COUNT(*) FROM ${DbSchema.tableBooks}'),
      );
      return count ?? 0;
    } catch (e, st) {
      throw StorageException(
        'Failed to count books.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Map<String, Object?> _toRow(Book book) => <String, Object?>{
    DbSchema.colId: book.id,
    DbSchema.colTitle: book.title,
    DbSchema.colAuthor: book.author,
    DbSchema.colSourceUri: book.sourceUri,
    DbSchema.colLocalPath: book.localPath,
    DbSchema.colFileName: book.fileName,
    DbSchema.colFileSize: book.fileSize,
    DbSchema.colPageCount: book.pageCount,
    DbSchema.colSegmentCount: book.segmentCount,
    DbSchema.colCoverPath: book.coverPath,
    DbSchema.colImportStatus: book.importStatus.storageValue,
    DbSchema.colErrorMessage: book.errorMessage,
    DbSchema.colIsScannedPdf: book.isScannedPdf ? 1 : 0,
    DbSchema.colOcrCompletedPages: book.ocrCompletedPages,
    DbSchema.colCreatedAt: DbSchema.formatTimestamp(book.createdAt),
    DbSchema.colUpdatedAt: DbSchema.formatTimestamp(book.updatedAt),
  };

  Book _fromRow(Map<String, Object?> row) => Book(
    id: row[DbSchema.colId]! as String,
    title: row[DbSchema.colTitle]! as String,
    author: row[DbSchema.colAuthor] as String?,
    sourceUri: row[DbSchema.colSourceUri]! as String,
    localPath: row[DbSchema.colLocalPath]! as String,
    fileName: row[DbSchema.colFileName]! as String,
    fileSize: row[DbSchema.colFileSize]! as int,
    pageCount: row[DbSchema.colPageCount]! as int,
    segmentCount: row[DbSchema.colSegmentCount]! as int,
    coverPath: row[DbSchema.colCoverPath] as String?,
    importStatus: BookImportStatus.fromStorageValue(
      row[DbSchema.colImportStatus] as String?,
    ),
    errorMessage: row[DbSchema.colErrorMessage] as String?,
    isScannedPdf: ((row[DbSchema.colIsScannedPdf] as int?) ?? 0) != 0,
    ocrCompletedPages: (row[DbSchema.colOcrCompletedPages] as int?) ?? 0,
    createdAt: DbSchema.parseTimestamp(row[DbSchema.colCreatedAt]! as String),
    updatedAt: DbSchema.parseTimestamp(row[DbSchema.colUpdatedAt]! as String),
  );
}
