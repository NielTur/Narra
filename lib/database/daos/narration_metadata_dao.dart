import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/db_schema.dart';
import 'package:narra/features/narration/domain/narration_metadata.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:sqflite/sqflite.dart' as sqflite;

/// Data access object for the `narration_metadata` table (`UNIQUE(segment_id)`).
class NarrationMetadataDao {
  const NarrationMetadataDao(this._appDatabase);

  final AppDatabase _appDatabase;

  static const String _upsertSql = '''
    INSERT INTO ${DbSchema.tableNarrationMetadata} (
      ${DbSchema.colId},
      ${DbSchema.colSegmentId},
      ${DbSchema.colMood},
      ${DbSchema.colIntensity},
      ${DbSchema.colRateMultiplier},
      ${DbSchema.colPitchAdjustment},
      ${DbSchema.colPauseAfterMs},
      ${DbSchema.colSource},
      ${DbSchema.colConfidence},
      ${DbSchema.colAnalysisVersion},
      ${DbSchema.colUpdatedAt}
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(${DbSchema.colSegmentId}) DO UPDATE SET
      ${DbSchema.colMood} = excluded.${DbSchema.colMood},
      ${DbSchema.colIntensity} = excluded.${DbSchema.colIntensity},
      ${DbSchema.colRateMultiplier} = excluded.${DbSchema.colRateMultiplier},
      ${DbSchema.colPitchAdjustment} = excluded.${DbSchema.colPitchAdjustment},
      ${DbSchema.colPauseAfterMs} = excluded.${DbSchema.colPauseAfterMs},
      ${DbSchema.colSource} = excluded.${DbSchema.colSource},
      ${DbSchema.colConfidence} = excluded.${DbSchema.colConfidence},
      ${DbSchema.colAnalysisVersion} = excluded.${DbSchema.colAnalysisVersion},
      ${DbSchema.colUpdatedAt} = excluded.${DbSchema.colUpdatedAt}
  ''';

  Future<void> upsertMetadata(NarrationMetadata metadata) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      await db.rawInsert(_upsertSql, _toArgs(metadata));
    } catch (e, st) {
      throw StorageException(
        'Failed to upsert narration metadata for segment ${metadata.segmentId}.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<void> upsertMetadataBatch(List<NarrationMetadata> items) async {
    if (items.isEmpty) return;
    try {
      final sqflite.Database db = await _appDatabase.database;
      await db.transaction((sqflite.Transaction txn) async {
        final sqflite.Batch batch = txn.batch();
        for (final NarrationMetadata item in items) {
          batch.rawInsert(_upsertSql, _toArgs(item));
        }
        await batch.commit(noResult: true);
      });
    } catch (e, st) {
      throw StorageException(
        'Failed to batch upsert ${items.length} narration metadata rows.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<NarrationMetadata?> getBySegmentId(String segmentId) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableNarrationMetadata,
        where: '${DbSchema.colSegmentId} = ?',
        whereArgs: <Object?>[segmentId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return _fromRow(rows.first);
    } catch (e, st) {
      throw StorageException(
        'Failed to load narration metadata for segment $segmentId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<Map<String, NarrationMetadata>> getBySegmentIds(
    List<String> segmentIds,
  ) async {
    if (segmentIds.isEmpty) return const <String, NarrationMetadata>{};
    try {
      final sqflite.Database db = await _appDatabase.database;
      final Map<String, NarrationMetadata> result =
          <String, NarrationMetadata>{};
      // Chunk IN-clauses to stay safely under SQLite's bind-variable limit.
      const int chunkSize = 400;
      for (int i = 0; i < segmentIds.length; i += chunkSize) {
        final int end = i + chunkSize < segmentIds.length
            ? i + chunkSize
            : segmentIds.length;
        final List<String> slice = segmentIds.sublist(i, end);
        final String placeholders = List<String>.filled(
          slice.length,
          '?',
        ).join(', ');
        final List<Map<String, Object?>> rows = await db.query(
          DbSchema.tableNarrationMetadata,
          where: '${DbSchema.colSegmentId} IN ($placeholders)',
          whereArgs: slice,
        );
        for (final Map<String, Object?> row in rows) {
          final NarrationMetadata item = _fromRow(row);
          result[item.segmentId] = item;
        }
      }
      return result;
    } catch (e, st) {
      throw StorageException(
        'Failed to load narration metadata for ${segmentIds.length} segments.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<Map<String, NarrationMetadata>> getAllForBook(String bookId) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.rawQuery(
        '''
        SELECT nm.*
        FROM ${DbSchema.tableNarrationMetadata} nm
        INNER JOIN ${DbSchema.tableTextSegments} ts
          ON ts.${DbSchema.colId} = nm.${DbSchema.colSegmentId}
        WHERE ts.${DbSchema.colBookId} = ?
        ORDER BY ts.${DbSchema.colSequenceNo} ASC
        ''',
        <Object?>[bookId],
      );
      return <String, NarrationMetadata>{
        for (final Map<String, Object?> row in rows)
          row[DbSchema.colSegmentId]! as String: _fromRow(row),
      };
    } catch (e, st) {
      throw StorageException(
        'Failed to load narration metadata for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<int> deleteBySegmentId(String segmentId) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      return await db.delete(
        DbSchema.tableNarrationMetadata,
        where: '${DbSchema.colSegmentId} = ?',
        whereArgs: <Object?>[segmentId],
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to delete narration metadata for segment $segmentId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<int> deleteForBook(String bookId) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      return await db.rawDelete(
        '''
        DELETE FROM ${DbSchema.tableNarrationMetadata}
        WHERE ${DbSchema.colSegmentId} IN (
          SELECT ${DbSchema.colId}
          FROM ${DbSchema.tableTextSegments}
          WHERE ${DbSchema.colBookId} = ?
        )
        ''',
        <Object?>[bookId],
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to clear narration metadata for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Clears cached pacing analysis across all books. Pass [source] to clear
  /// only a specific origin (e.g. [NarrationSource.ai]), or omit to clear all.
  Future<int> clearAllCache({NarrationSource? source}) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      return await db.delete(
        DbSchema.tableNarrationMetadata,
        where: source != null ? '${DbSchema.colSource} = ?' : null,
        whereArgs: source != null ? <Object?>[source.storageValue] : null,
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to clear narration analysis cache.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  List<Object?> _toArgs(NarrationMetadata metadata) => <Object?>[
    metadata.id,
    metadata.segmentId,
    metadata.mood.storageValue,
    AppLimits.clampUnitScore(metadata.intensity),
    AppLimits.clampRateMultiplier(metadata.rateMultiplier),
    metadata.pitchAdjustment != null
        ? AppLimits.clampPitchAdjustment(metadata.pitchAdjustment!)
        : null,
    AppLimits.clampPauseMs(metadata.pauseAfterMs),
    metadata.source.storageValue,
    metadata.confidence != null
        ? AppLimits.clampUnitScore(metadata.confidence!)
        : null,
    metadata.analysisVersion,
    DbSchema.formatTimestamp(metadata.updatedAt),
  ];

  NarrationMetadata _fromRow(Map<String, Object?> row) => NarrationMetadata(
    id: row[DbSchema.colId]! as String,
    segmentId: row[DbSchema.colSegmentId]! as String,
    mood: NarrationMood.fromStorageValue(row[DbSchema.colMood] as String?),
    intensity: (row[DbSchema.colIntensity]! as num).toDouble(),
    rateMultiplier: (row[DbSchema.colRateMultiplier]! as num).toDouble(),
    pitchAdjustment: (row[DbSchema.colPitchAdjustment] as num?)?.toDouble(),
    pauseAfterMs: row[DbSchema.colPauseAfterMs]! as int,
    source: NarrationSource.fromStorageValue(
      row[DbSchema.colSource] as String?,
    ),
    confidence: (row[DbSchema.colConfidence] as num?)?.toDouble(),
    analysisVersion: row[DbSchema.colAnalysisVersion]! as String,
    updatedAt: DbSchema.parseTimestamp(row[DbSchema.colUpdatedAt]! as String),
  );
}
