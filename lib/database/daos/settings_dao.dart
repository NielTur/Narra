import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/db_schema.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:sqflite/sqflite.dart' as sqflite;

/// Data access object for the single-row `user_settings` table (`id = 1`).
class SettingsDao {
  const SettingsDao(this._appDatabase);

  final AppDatabase _appDatabase;

  Future<UserSettings> getSettings() async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbSchema.tableUserSettings,
        where: '${DbSchema.colId} = ?',
        whereArgs: const <Object?>[UserSettings.defaultId],
        limit: 1,
      );
      if (rows.isEmpty) {
        final UserSettings defaults = UserSettings.defaults();
        await saveSettings(defaults);
        return defaults;
      }
      return _fromRow(rows.first);
    } catch (e, st) {
      throw StorageException(
        'Failed to load user settings.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<void> saveSettings(UserSettings settings) async {
    try {
      final sqflite.Database db = await _appDatabase.database;
      await db.insert(
        DbSchema.tableUserSettings,
        _toRow(settings),
        conflictAlgorithm: sqflite.ConflictAlgorithm.replace,
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to save user settings.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<UserSettings> resetToDefaults() async {
    final UserSettings defaults = UserSettings.defaults();
    await saveSettings(defaults);
    return defaults;
  }

  Map<String, Object?> _toRow(UserSettings settings) => <String, Object?>{
    DbSchema.colId: UserSettings.defaultId,
    DbSchema.colAdaptivePacingEnabled: settings.adaptivePacingEnabled ? 1 : 0,
    DbSchema.colBaseRate: AppLimits.clampBaseRate(settings.baseRate),
    DbSchema.colSelectedVoice: settings.selectedVoice,
    DbSchema.colPitch: AppLimits.clampPitch(settings.pitch),
    DbSchema.colAppTheme: settings.appTheme.storageValue,
    DbSchema.colReaderTheme: settings.readerTheme.storageValue,
    DbSchema.colFontSize: AppLimits.clampFontSize(settings.fontSize),
    DbSchema.colAutoScrollEnabled: settings.autoScrollEnabled ? 1 : 0,
    DbSchema.colAiAnalysisEnabled: settings.aiAnalysisEnabled ? 1 : 0,
    DbSchema.colAiConsentAccepted: settings.aiConsentAccepted ? 1 : 0,
    DbSchema.colUseGeminiTts: settings.useGeminiTts ? 1 : 0,
    DbSchema.colGeminiVoiceName: AppLimits.normalizeGeminiVoiceName(
      settings.geminiVoiceName,
    ),
    DbSchema.colReadFootnotesAloud: settings.readFootnotesAloud ? 1 : 0,
    DbSchema.colNaturalOfflineProsody: settings.naturalOfflineProsody ? 1 : 0,
    DbSchema.colUpdatedAt: DbSchema.formatTimestamp(settings.updatedAt),
  };

  UserSettings _fromRow(Map<String, Object?> row) => UserSettings(
    id: row[DbSchema.colId]! as int,
    adaptivePacingEnabled: (row[DbSchema.colAdaptivePacingEnabled]! as int) != 0,
    baseRate: (row[DbSchema.colBaseRate]! as num).toDouble(),
    selectedVoice: row[DbSchema.colSelectedVoice] as String?,
    pitch: (row[DbSchema.colPitch]! as num).toDouble(),
    appTheme: AppThemeMode.fromStorageValue(row[DbSchema.colAppTheme] as String?),
    readerTheme: ReaderThemeMode.fromStorageValue(
      row[DbSchema.colReaderTheme] as String?,
    ),
    fontSize: (row[DbSchema.colFontSize]! as num).toDouble(),
    autoScrollEnabled: (row[DbSchema.colAutoScrollEnabled]! as int) != 0,
    aiAnalysisEnabled: (row[DbSchema.colAiAnalysisEnabled]! as int) != 0,
    aiConsentAccepted: (row[DbSchema.colAiConsentAccepted]! as int) != 0,
    useGeminiTts: ((row[DbSchema.colUseGeminiTts] as int?) ?? 0) != 0,
    geminiVoiceName: AppLimits.normalizeGeminiVoiceName(
      row[DbSchema.colGeminiVoiceName] as String?,
    ),
    readFootnotesAloud: ((row[DbSchema.colReadFootnotesAloud] as int?) ?? 1) != 0,
    naturalOfflineProsody:
        ((row[DbSchema.colNaturalOfflineProsody] as int?) ?? 1) != 0,
    updatedAt: DbSchema.parseTimestamp(row[DbSchema.colUpdatedAt]! as String),
  );
}
