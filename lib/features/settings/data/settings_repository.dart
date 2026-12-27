import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/database/daos/narration_metadata_dao.dart';
import 'package:narra/database/daos/settings_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/settings/domain/user_settings.dart';

/// Repository coordinating local user preference persistence and cached
/// narration analysis cleanup.
class SettingsRepository {
  const SettingsRepository({
    required SettingsDao settingsDao,
    required NarrationMetadataDao narrationMetadataDao,
  }) : _settingsDao = settingsDao,
       _narrationMetadataDao = narrationMetadataDao;

  final SettingsDao _settingsDao;
  final NarrationMetadataDao _narrationMetadataDao;

  Future<UserSettings> loadSettings() => _settingsDao.getSettings();

  Future<void> saveSettings(UserSettings settings) =>
      _settingsDao.saveSettings(settings);

  Future<UserSettings> resetToDefaults() => _settingsDao.resetToDefaults();

  Future<int> clearAnalysisCache({NarrationSource? source}) =>
      _narrationMetadataDao.clearAllCache(source: source);
}

final Provider<SettingsRepository> settingsRepositoryProvider =
    Provider<SettingsRepository>((ref) {
      return SettingsRepository(
        settingsDao: ref.watch(settingsDaoProvider),
        narrationMetadataDao: ref.watch(narrationMetadataDaoProvider),
      );
    });
