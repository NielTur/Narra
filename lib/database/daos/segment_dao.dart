import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/db_schema.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:sqflite/sqflite.dart' as sqflite;

/// Data access object for the `text_segments` table with transactional batch
/// insertion for fast, atomic PDF text storage.
class SegmentDao {
  const SegmentDao(this._appDatabase);

  final AppDatabase _appDatabase;

  /// Inserts all [segments] inside a single SQLite transaction using a batch.
  Future<void> insertSegmentsBatch(List<TextSegment> segments) async {
    if (segments.isEmpty) return;
    try {
      final sqflite.Database db = await _appDatabase.database;
      await db.transaction((sqflite.Transaction txn) async {
        final sqflite.Batch batch = txn.batch();
        for (final TextSegment segment in segments) {
          batch.insert(
            DbSchema.tableTextSegments,
            _toRow(segment),
            conflictAlgorithm: sqflite.ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      });
    } catch (e, st) {
      throw StorageException(
        'Failed to batch insert ${segments.length} text segments.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Atomically replaces all existing segments for [bookId] with [segments].
  Future<void> replaceBookSegments({
    required String bookId,
    required List<TextSegment> segments,
  }) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      await db.transaction((sqflite.Transaction txn) async {
        await txn.delete(
          DbSchema.tableTextSegments,
          where: '${DbSchema.colBookId} = ?',
          whereArgs: <Object?>[bookId],
        );
        if (segments.isNotEmpty) {
          final sqflite.Batch batch = txn.batch();
          for (final TextSegment segment in segments) {
            batch.insert(
              DbSchema.tableTextSegments,
              _toRow(segment),
              conflictAlgorithm: sqflite.ConflictAlgorithm.replace,
            );
          }
          await batch.commit(noResult: true);
        }
      });
    } catch (e, st) {
      throw StorageException(
        'Failed to replace segments for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Returns the next contiguous `sequence_no` for [bookId] (`0` when no
  /// segments exist yet, or `MAX(sequence_no) + 1`).
  Future<int> getNextSequenceNo(String bookId) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.rawQuery(
        'SELECT MAX(${DbSchema.colSequenceNo}) AS max_seq '
        'FROM ${DbSchema.tableTextSegments} '
        'WHERE ${DbSchema.colBookId} = ?',
        <Object?>[bookId],
      );
      if (rows.isEmpty) return 0;
      final Object? rawMax = rows.first['max_seq'];
      if (rawMax == null) return 0;
      return (rawMax as int) + 1;
    } catch (e, st) {
      throw StorageException(
        'Failed to resolve next sequence number for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Atomically appends [newSegments] for [bookId] and updates the parent
  /// `books` OCR checkpoint (`ocr_completed_pages`, `segment_count`,
  /// `page_count`, `is_scanned_pdf`, `updated_at`) inside a single SQLite
  /// transaction.
  ///
  /// Existing segments are NEVER deleted so user bookmarks and narration
  /// metadata on earlier batches remain 100% preserved.
  Future<({int totalSegmentCount, int ocrCompletedPages})> appendOcrBatchAtomic({
    required String bookId,
    required List<TextSegment> newSegments,
    required int ocrCompletedPages,
    required int totalPageCount,
    bool isScannedPdf = true,
    DateTime? updatedAt,
  }) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final int safeCompleted = totalPageCount > 0
          ? ocrCompletedPages.clamp(0, totalPageCount)
          : (ocrCompletedPages < 0 ? 0 : ocrCompletedPages);

      return await db.transaction<
        ({int totalSegmentCount, int ocrCompletedPages})
      >((sqflite.Transaction txn) async {
        if (newSegments.isNotEmpty) {
          final sqflite.Batch batch = txn.batch();
          for (final TextSegment segment in newSegments) {
            batch.insert(
              DbSchema.tableTextSegments,
              _toRow(segment),
              conflictAlgorithm: sqflite.ConflictAlgorithm.abort,
            );
          }
          await batch.commit(noResult: true);
        }

        final int totalSegmentCount =
            sqflite.Sqflite.firstIntValue(
              await txn.rawQuery(
                'SELECT COUNT(*) FROM ${DbSchema.tableTextSegments} '
                'WHERE ${DbSchema.colBookId} = ?',
                <Object?>[bookId],
              ),
            ) ??
            0;

        final Map<String, Object?> bookUpdates = <String, Object?>{
          DbSchema.colIsScannedPdf: isScannedPdf ? 1 : 0,
          DbSchema.colOcrCompletedPages: safeCompleted,
          DbSchema.colSegmentCount: totalSegmentCount,
          DbSchema.colImportStatus: BookImportStatus.ready.storageValue,
          DbSchema.colUpdatedAt: DbSchema.formatTimestamp(
            updatedAt ?? DateTime.now(),
          ),
        };
        if (totalPageCount > 0) {
          bookUpdates[DbSchema.colPageCount] = totalPageCount;
        }

        await txn.update(
          DbSchema.tableBooks,
          bookUpdates,
          where: '${DbSchema.colId} = ?',
          whereArgs: <Object?>[bookId],
        );

        return (
          totalSegmentCount: totalSegmentCount,
          ocrCompletedPages: safeCompleted,
        );
      });
    } catch (e, st) {
      throw StorageException(
        'Failed to atomically append OCR batch for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<List<TextSegment>> getSegmentsForBook(
    String bookId, {
    int? limit,
    int? offset,
  }) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableTextSegments,
        where: '${DbSchema.colBookId} = ?',
        whereArgs: <Object?>[bookId],
        orderBy: '${DbSchema.colSequenceNo} ASC',
        limit: limit,
        offset: offset,
      );
      return rows.map(_fromRow).toList(growable: false);
    } catch (e, st) {
      throw StorageException(
        'Failed to load segments for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<List<TextSegment>> getSegmentsByPage(
    String bookId,
    int pageNumber,
  ) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableTextSegments,
        where: '${DbSchema.colBookId} = ? AND ${DbSchema.colPageNumber} = ?',
        whereArgs: <Object?>[bookId, pageNumber],
        orderBy: '${DbSchema.colSequenceNo} ASC',
      );
      return rows.map(_fromRow).toList(growable: false);
    } catch (e, st) {
      throw StorageException(
        'Failed to load page $pageNumber segments for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<TextSegment?> getSegmentById(String id) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableTextSegments,
        where: '${DbSchema.colId} = ?',
        whereArgs: <Object?>[id],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return _fromRow(rows.first);
    } catch (e, st) {
      throw StorageException(
        'Failed to load text segment $id.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<TextSegment?> getSegmentBySequence(
    String bookId,
    int sequenceNo,
  ) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableTextSegments,
        where: '${DbSchema.colBookId} = ? AND ${DbSchema.colSequenceNo} = ?',
        whereArgs: <Object?>[bookId, sequenceNo],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return _fromRow(rows.first);
    } catch (e, st) {
      throw StorageException(
        'Failed to load segment #$sequenceNo for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<List<TextSegment>> getSegmentWindow({
    required String bookId,
    required int startSequenceNo,
    required int count,
  }) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableTextSegments,
        where: '${DbSchema.colBookId} = ? AND ${DbSchema.colSequenceNo} >= ?',
        whereArgs: <Object?>[bookId, startSequenceNo],
        orderBy: '${DbSchema.colSequenceNo} ASC',
        limit: count,
      );
      return rows.map(_fromRow).toList(growable: false);
    } catch (e, st) {
      throw StorageException(
        'Failed to load segment window for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<int> countSegmentsForBook(String bookId) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final int? count = sqflite.Sqflite.firstIntValue(
        await db.rawQuery(
          'SELECT COUNT(*) FROM ${DbSchema.tableTextSegments} WHERE ${DbSchema.colBookId} = ?',
          <Object?>[bookId],
        ),
      );
      return count ?? 0;
    } catch (e, st) {
      throw StorageException(
        'Failed to count segments for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<int> deleteSegmentsForBook(String bookId) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      return await db.delete(
        DbSchema.tableTextSegments,
        where: '${DbSchema.colBookId} = ?',
        whereArgs: <Object?>[bookId],
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to delete segments for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Map<String, Object?> _toRow(TextSegment segment) => <String, Object?>{
    DbSchema.colId: segment.id,
    DbSchema.colBookId: segment.bookId,
    DbSchema.colSequenceNo: segment.sequenceNo,
    DbSchema.colPageNumber: segment.pageNumber,
    DbSchema.colParagraphIndex: segment.paragraphIndex,
    DbSchema.colContent: segment.content,
    DbSchema.colCharCount: segment.charCount,
    DbSchema.colStartOffset: segment.startOffset,
    DbSchema.colEndOffset: segment.endOffset,
    DbSchema.colSegmentType: segment.segmentType.dbValue,
    DbSchema.colCreatedAt: DbSchema.formatTimestamp(segment.createdAt),
  };

  TextSegment _fromRow(Map<String, Object?> row) => TextSegment(
    id: row[DbSchema.colId]! as String,
    bookId: row[DbSchema.colBookId]! as String,
    sequenceNo: row[DbSchema.colSequenceNo]! as int,
    pageNumber: row[DbSchema.colPageNumber] as int?,
    paragraphIndex: row[DbSchema.colParagraphIndex]! as int,
    content: row[DbSchema.colContent]! as String,
    charCount: row[DbSchema.colCharCount]! as int,
    startOffset: row[DbSchema.colStartOffset] as int?,
    endOffset: row[DbSchema.colEndOffset] as int?,
    segmentType: SegmentType.fromDbValue(row[DbSchema.colSegmentType] as String?),
    createdAt: DbSchema.parseTimestamp(row[DbSchema.colCreatedAt]! as String),
  );
}
