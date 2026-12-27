import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:narra/core/services/secure_storage_service.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/bookmark_dao.dart';
import 'package:narra/database/daos/narration_metadata_dao.dart';
import 'package:narra/database/daos/progress_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/database/daos/settings_dao.dart';

/// Core database and local infrastructure Riverpod providers shared across all
/// NARRA feature modules.
final Provider<AppDatabase> appDatabaseProvider = Provider<AppDatabase>((ref) {
  final AppDatabase db = AppDatabase();
  ref.onDispose(() {
    db.close();
  });
  return db;
});

final Provider<BookDao> bookDaoProvider = Provider<BookDao>((ref) {
  return BookDao(ref.watch(appDatabaseProvider));
});

final Provider<SegmentDao> segmentDaoProvider = Provider<SegmentDao>((ref) {
  return SegmentDao(ref.watch(appDatabaseProvider));
});

final Provider<ProgressDao> progressDaoProvider = Provider<ProgressDao>((ref) {
  return ProgressDao(ref.watch(appDatabaseProvider));
});

final Provider<BookmarkDao> bookmarkDaoProvider = Provider<BookmarkDao>((ref) {
  return BookmarkDao(ref.watch(appDatabaseProvider));
});

final Provider<NarrationMetadataDao> narrationMetadataDaoProvider =
    Provider<NarrationMetadataDao>((ref) {
      return NarrationMetadataDao(ref.watch(appDatabaseProvider));
    });

final Provider<SettingsDao> settingsDaoProvider = Provider<SettingsDao>((ref) {
  return SettingsDao(ref.watch(appDatabaseProvider));
});

final Provider<FileVaultService> fileVaultServiceProvider =
    Provider<FileVaultService>((ref) {
      return FileVaultService();
    });

final Provider<SecureStorageService> secureStorageServiceProvider =
    Provider<SecureStorageService>((ref) {
      return SecureStorageService();
    });
