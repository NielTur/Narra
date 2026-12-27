import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/narration_metadata_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/database/daos/settings_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/data/tts_providers.dart';
import 'package:narra/features/narration/domain/narration_metadata.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:narra/features/settings/presentation/settings_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MockVoiceTtsAdapter implements TtsAdapter {
  _MockVoiceTtsAdapter({this.voices = const <TtsVoiceInfo>[], this.throwOnVoices = false});

  final List<TtsVoiceInfo> voices;
  final bool throwOnVoices;

  @override
  Future<List<TtsVoiceInfo>> getAvailableVoices() async {
    if (throwOnVoices) {
      throw StateError('TTS unavailable');
    }
    return voices;
  }

  @override
  Future<void> dispose() async {}

  @override
  Future<void> initialize() async {}

  @override
  void setOnAudioInterruption(VoidCallback? callback) {}

  @override
  void setOnCancel(VoidCallback? callback) {}

  @override
  void setOnComplete(VoidCallback? callback) {}

  @override
  void setOnError(TtsErrorCallback? callback) {}

  @override
  void setOnProgress(TtsProgressCallback? callback) {}

  @override
  void setOnStart(VoidCallback? callback) {}

  @override
  Future<void> setPitch(double pitch) async {}

  @override
  Future<void> setSpeechRate(double logicalRate) async {}

  @override
  Future<void> setVoice(String? voiceName) async {}

  @override
  Future<void> speak(String text) async {}

  @override
  Future<void> stop() async {}
}

void main() {
  sqfliteFfiInit();

  final DateTime baseTime = DateTime.utc(2026, 12, 23, 15, 0, 0);

  test('persists all setting updates with safety clamping and reloads cleanly', () async {
    final AppDatabase db = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      inMemory: true,
    );
    await db.database;
    addTearDown(db.close);

    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(db),
        ttsAdapterProvider.overrideWithValue(_MockVoiceTtsAdapter()),
      ],
    );
    addTearDown(container.dispose);

    final UserSettings initial = await container.read(
      settingsControllerProvider.future,
    );
    expect(initial.baseRate, AppLimits.defaultBaseRate);
    expect(initial.adaptivePacingEnabled, isTrue);
    expect(initial.appTheme, AppThemeMode.dark);
    expect(initial.readerTheme, ReaderThemeMode.dark);
    expect(initial.fontSize, AppLimits.defaultFontSize);
    expect(initial.autoScrollEnabled, isTrue);

    final SettingsController controller = container.read(
      settingsControllerProvider.notifier,
    );

    // Update all preferences, including out-of-range values to test clamping.
    await controller.updateBaseRate(5.0); // Clamped to maxBaseRate (2.0)
    await controller.updateAdaptivePacing(false);
    await controller.updateSelectedVoice('id-id-x-dfz-local');
    await controller.updatePitch(0.1); // Clamped to minPitch (0.5)
    await controller.updateAppTheme(AppThemeMode.light);
    await controller.updateReaderTheme(ReaderThemeMode.sepia);
    await controller.updateFontSize(48.0); // Clamped to maxFontSize (32.0)
    await controller.updateAutoScroll(false);

    final UserSettings inMemory = container
        .read(settingsControllerProvider)
        .requireValue;
    expect(inMemory.baseRate, AppLimits.maxBaseRate);
    expect(inMemory.adaptivePacingEnabled, isFalse);
    expect(inMemory.selectedVoice, 'id-id-x-dfz-local');
    expect(inMemory.pitch, AppLimits.minPitch);
    expect(inMemory.appTheme, AppThemeMode.light);
    expect(inMemory.readerTheme, ReaderThemeMode.sepia);
    expect(inMemory.fontSize, AppLimits.maxFontSize);
    expect(inMemory.autoScrollEnabled, isFalse);

    // Verify persisted in SQLite via SettingsDao directly.
    final UserSettings reloaded = await SettingsDao(db).getSettings();
    expect(reloaded.baseRate, AppLimits.maxBaseRate);
    expect(reloaded.adaptivePacingEnabled, isFalse);
    expect(reloaded.selectedVoice, 'id-id-x-dfz-local');
    expect(reloaded.pitch, AppLimits.minPitch);
    expect(reloaded.appTheme, AppThemeMode.light);
    expect(reloaded.readerTheme, ReaderThemeMode.sepia);
    expect(reloaded.fontSize, AppLimits.maxFontSize);
    expect(reloaded.autoScrollEnabled, isFalse);

    // Clearing voice back to device default (null).
    await controller.updateSelectedVoice(null);
    expect((await SettingsDao(db).getSettings()).selectedVoice, isNull);
  });

  test('clearAnalysisCache removes cached narration_metadata without affecting books or segments', () async {
    final AppDatabase db = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      inMemory: true,
    );
    await db.database;
    addTearDown(db.close);

    final Book book = Book(
      id: 'book-cache',
      title: 'Cached Story',
      sourceUri: 'content://test/cache.pdf',
      localPath: '/vault/cache.pdf',
      fileName: 'cache.pdf',
      fileSize: 2048,
      pageCount: 1,
      segmentCount: 2,
      importStatus: BookImportStatus.ready,
      createdAt: baseTime,
      updatedAt: baseTime,
    );
    await BookDao(db).insertBook(book);
    await SegmentDao(db).insertSegmentsBatch(<TextSegment>[
      TextSegment(
        id: 's1',
        bookId: book.id,
        sequenceNo: 0,
        pageNumber: 1,
        paragraphIndex: 0,
        content: 'First paragraph.',
        charCount: 16,
        createdAt: baseTime,
      ),
      TextSegment(
        id: 's2',
        bookId: book.id,
        sequenceNo: 1,
        pageNumber: 1,
        paragraphIndex: 1,
        content: 'Second paragraph.',
        charCount: 17,
        createdAt: baseTime,
      ),
    ]);

    final NarrationMetadataDao metaDao = NarrationMetadataDao(db);
    await metaDao.upsertMetadataBatch(<NarrationMetadata>[
      NarrationMetadata(
        id: 'nm-1',
        segmentId: 's1',
        mood: NarrationMood.calm,
        intensity: 0.3,
        rateMultiplier: 1.0,
        pauseAfterMs: 300,
        source: NarrationSource.ruleBased,
        analysisVersion: 'rule-v1',
        updatedAt: baseTime,
      ),
      NarrationMetadata(
        id: 'nm-2',
        segmentId: 's2',
        mood: NarrationMood.tense,
        intensity: 0.8,
        rateMultiplier: 0.9,
        pauseAfterMs: 600,
        source: NarrationSource.ruleBased,
        analysisVersion: 'rule-v1',
        updatedAt: baseTime,
      ),
    ]);

    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(db),
        ttsAdapterProvider.overrideWithValue(_MockVoiceTtsAdapter()),
      ],
    );
    addTearDown(container.dispose);

    await container.read(settingsControllerProvider.future);
    final int revBefore = container.read(analysisCacheRevisionProvider);

    final int deleted = await container
        .read(settingsControllerProvider.notifier)
        .clearAnalysisCache();

    expect(deleted, 2);
    expect(container.read(analysisCacheRevisionProvider), revBefore + 1);
    expect(await metaDao.getAllForBook(book.id), isEmpty);
    // Books & segments stay intact.
    expect(await BookDao(db).getBookById(book.id), isNotNull);
    expect(await SegmentDao(db).countSegmentsForBook(book.id), 2);
  });

  test('availableVoicesProvider returns installed voices and safely falls back to empty list on error', () async {
    final ProviderContainer okContainer = ProviderContainer(
      overrides: <Override>[
        ttsAdapterProvider.overrideWithValue(
          _MockVoiceTtsAdapter(
            voices: const <TtsVoiceInfo>[
              TtsVoiceInfo(name: 'id-id-x-dfz-local', locale: 'id-ID'),
            ],
          ),
        ),
      ],
    );
    addTearDown(okContainer.dispose);

    final List<TtsVoiceInfo> voices = await okContainer.read(
      availableVoicesProvider.future,
    );
    expect(voices.length, 1);
    expect(voices.single.name, 'id-id-x-dfz-local');
    expect(voices.single.locale, 'id-ID');

    final ProviderContainer failContainer = ProviderContainer(
      overrides: <Override>[
        ttsAdapterProvider.overrideWithValue(
          _MockVoiceTtsAdapter(throwOnVoices: true),
        ),
      ],
    );
    addTearDown(failContainer.dispose);

    final List<TtsVoiceInfo> emptyFallback = await failContainer.read(
      availableVoicesProvider.future,
    );
    expect(emptyFallback, isEmpty);
  });
}
