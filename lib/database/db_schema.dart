import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/constants/pacing_defaults.dart';
import 'package:narra/features/settings/domain/user_settings.dart';

/// SQLite schema definitions, table names, column constants, and DDL statements
/// for NARRA local database (version 5).
abstract final class DbSchema {
  static const String databaseName = 'narra.db';
  static const int databaseVersion = 5;

  // Table names
  static const String tableBooks = 'books';
  static const String tableReadingProgress = 'reading_progress';
  static const String tableTextSegments = 'text_segments';
  static const String tableNarrationMetadata = 'narration_metadata';
  static const String tableBookmarks = 'bookmarks';
  static const String tableUserSettings = 'user_settings';

  // Common columns
  static const String colId = 'id';
  static const String colBookId = 'book_id';
  static const String colSegmentId = 'segment_id';
  static const String colCreatedAt = 'created_at';
  static const String colUpdatedAt = 'updated_at';

  // books columns
  static const String colTitle = 'title';
  static const String colAuthor = 'author';
  static const String colSourceUri = 'source_uri';
  static const String colLocalPath = 'local_path';
  static const String colFileName = 'file_name';
  static const String colFileSize = 'file_size';
  static const String colPageCount = 'page_count';
  static const String colSegmentCount = 'segment_count';
  static const String colCoverPath = 'cover_path';
  static const String colImportStatus = 'import_status';
  static const String colErrorMessage = 'error_message';
  static const String colIsScannedPdf = 'is_scanned_pdf';
  static const String colOcrCompletedPages = 'ocr_completed_pages';

  // reading_progress columns
  static const String colCurrentPage = 'current_page';
  static const String colCurrentSegmentId = 'current_segment_id';
  static const String colCurrentSegmentIndex = 'current_segment_index';
  static const String colProgressPercent = 'progress_percent';
  static const String colLastOpenedAt = 'last_opened_at';

  // text_segments columns
  static const String colSequenceNo = 'sequence_no';
  static const String colPageNumber = 'page_number';
  static const String colParagraphIndex = 'paragraph_index';
  static const String colContent = 'content';
  static const String colCharCount = 'char_count';
  static const String colStartOffset = 'start_offset';
  static const String colEndOffset = 'end_offset';
  static const String colSegmentType = 'segment_type';

  // narration_metadata columns
  static const String colMood = 'mood';
  static const String colIntensity = 'intensity';
  static const String colRateMultiplier = 'rate_multiplier';
  static const String colPitchAdjustment = 'pitch_adjustment';
  static const String colPauseAfterMs = 'pause_after_ms';
  static const String colSource = 'source';
  static const String colConfidence = 'confidence';
  static const String colAnalysisVersion = 'analysis_version';

  // bookmarks columns
  static const String colLabel = 'label';
  static const String colExcerpt = 'excerpt';

  // user_settings columns (NO API key column per PRD 8.7)
  static const String colAdaptivePacingEnabled = 'adaptive_pacing_enabled';
  static const String colBaseRate = 'base_rate';
  static const String colSelectedVoice = 'selected_voice';
  static const String colPitch = 'pitch';
  static const String colAppTheme = 'app_theme';
  static const String colReaderTheme = 'reader_theme';
  static const String colFontSize = 'font_size';
  static const String colAutoScrollEnabled = 'auto_scroll_enabled';
  static const String colAiAnalysisEnabled = 'ai_analysis_enabled';
  static const String colAiConsentAccepted = 'ai_consent_accepted';
  static const String colUseGeminiTts = 'use_gemini_tts';
  static const String colGeminiVoiceName = 'gemini_voice_name';
  static const String colReadFootnotesAloud = 'read_footnotes_aloud';
  static const String colNaturalOfflineProsody = 'natural_offline_prosody';

  static const List<String> createTableStatements = <String>[
    '''
    CREATE TABLE $tableBooks (
      $colId TEXT PRIMARY KEY,
      $colTitle TEXT NOT NULL,
      $colAuthor TEXT,
      $colSourceUri TEXT NOT NULL,
      $colLocalPath TEXT NOT NULL,
      $colFileName TEXT NOT NULL,
      $colFileSize INTEGER NOT NULL,
      $colPageCount INTEGER NOT NULL DEFAULT 0,
      $colSegmentCount INTEGER NOT NULL DEFAULT 0,
      $colCoverPath TEXT,
      $colImportStatus TEXT NOT NULL DEFAULT 'pending',
      $colErrorMessage TEXT,
      $colIsScannedPdf INTEGER NOT NULL DEFAULT 0,
      $colOcrCompletedPages INTEGER NOT NULL DEFAULT 0,
      $colCreatedAt TEXT NOT NULL,
      $colUpdatedAt TEXT NOT NULL
    )
    ''',
    '''
    CREATE TABLE $tableReadingProgress (
      $colId TEXT PRIMARY KEY,
      $colBookId TEXT NOT NULL UNIQUE,
      $colCurrentPage INTEGER NOT NULL DEFAULT 1,
      $colCurrentSegmentId TEXT,
      $colCurrentSegmentIndex INTEGER NOT NULL DEFAULT 0,
      $colProgressPercent REAL NOT NULL DEFAULT 0.0,
      $colLastOpenedAt TEXT NOT NULL,
      $colUpdatedAt TEXT NOT NULL,
      FOREIGN KEY ($colBookId) REFERENCES $tableBooks($colId) ON DELETE CASCADE
    )
    ''',
    '''
    CREATE TABLE $tableTextSegments (
      $colId TEXT PRIMARY KEY,
      $colBookId TEXT NOT NULL,
      $colSequenceNo INTEGER NOT NULL,
      $colPageNumber INTEGER,
      $colParagraphIndex INTEGER NOT NULL,
      $colContent TEXT NOT NULL,
      $colCharCount INTEGER NOT NULL,
      $colStartOffset INTEGER,
      $colEndOffset INTEGER,
      $colSegmentType TEXT NOT NULL DEFAULT 'body',
      $colCreatedAt TEXT NOT NULL,
      FOREIGN KEY ($colBookId) REFERENCES $tableBooks($colId) ON DELETE CASCADE
    )
    ''',
    '''
    CREATE TABLE $tableNarrationMetadata (
      $colId TEXT PRIMARY KEY,
      $colSegmentId TEXT NOT NULL UNIQUE,
      $colMood TEXT NOT NULL DEFAULT 'unknown',
      $colIntensity REAL NOT NULL DEFAULT 0.25,
      $colRateMultiplier REAL NOT NULL DEFAULT 1.0,
      $colPitchAdjustment REAL,
      $colPauseAfterMs INTEGER NOT NULL DEFAULT ${AppLimits.defaultPauseMs},
      $colSource TEXT NOT NULL DEFAULT 'fallback',
      $colConfidence REAL,
      $colAnalysisVersion TEXT NOT NULL DEFAULT '${PacingDefaults.ruleAnalysisVersion}',
      $colUpdatedAt TEXT NOT NULL,
      FOREIGN KEY ($colSegmentId) REFERENCES $tableTextSegments($colId) ON DELETE CASCADE
    )
    ''',
    '''
    CREATE TABLE $tableBookmarks (
      $colId TEXT PRIMARY KEY,
      $colBookId TEXT NOT NULL,
      $colSegmentId TEXT NOT NULL,
      $colPageNumber INTEGER NOT NULL,
      $colLabel TEXT,
      $colExcerpt TEXT,
      $colCreatedAt TEXT NOT NULL,
      FOREIGN KEY ($colBookId) REFERENCES $tableBooks($colId) ON DELETE CASCADE,
      FOREIGN KEY ($colSegmentId) REFERENCES $tableTextSegments($colId) ON DELETE CASCADE
    )
    ''',
    '''
    CREATE TABLE $tableUserSettings (
      $colId INTEGER PRIMARY KEY CHECK ($colId = ${UserSettings.defaultId}),
      $colAdaptivePacingEnabled INTEGER NOT NULL DEFAULT 1,
      $colBaseRate REAL NOT NULL DEFAULT ${AppLimits.defaultBaseRate},
      $colSelectedVoice TEXT,
      $colPitch REAL NOT NULL DEFAULT ${AppLimits.defaultPitch},
      $colAppTheme TEXT NOT NULL DEFAULT 'dark',
      $colReaderTheme TEXT NOT NULL DEFAULT 'dark',
      $colFontSize REAL NOT NULL DEFAULT ${AppLimits.defaultFontSize},
      $colAutoScrollEnabled INTEGER NOT NULL DEFAULT 1,
      $colAiAnalysisEnabled INTEGER NOT NULL DEFAULT 0,
      $colAiConsentAccepted INTEGER NOT NULL DEFAULT 0,
      $colUseGeminiTts INTEGER NOT NULL DEFAULT 0,
      $colGeminiVoiceName TEXT NOT NULL DEFAULT '${AppLimits.defaultGeminiVoiceName}',
      $colReadFootnotesAloud INTEGER NOT NULL DEFAULT 1,
      $colNaturalOfflineProsody INTEGER NOT NULL DEFAULT 1,
      $colUpdatedAt TEXT NOT NULL
    )
    ''',
  ];

  static const String alterUserSettingsAddUseGeminiTts =
      'ALTER TABLE $tableUserSettings ADD COLUMN $colUseGeminiTts INTEGER NOT NULL DEFAULT 0';

  static const String alterUserSettingsAddGeminiVoiceName =
      "ALTER TABLE $tableUserSettings ADD COLUMN $colGeminiVoiceName TEXT NOT NULL DEFAULT '${AppLimits.defaultGeminiVoiceName}'";

  static const String alterTextSegmentsAddSegmentType =
      "ALTER TABLE $tableTextSegments ADD COLUMN $colSegmentType TEXT NOT NULL DEFAULT 'body'";

  static const String alterUserSettingsAddReadFootnotesAloud =
      'ALTER TABLE $tableUserSettings ADD COLUMN $colReadFootnotesAloud INTEGER NOT NULL DEFAULT 1';

  static const String alterUserSettingsAddNaturalOfflineProsody =
      'ALTER TABLE $tableUserSettings ADD COLUMN $colNaturalOfflineProsody INTEGER NOT NULL DEFAULT 1';

  static const String alterBooksAddIsScannedPdf =
      'ALTER TABLE $tableBooks ADD COLUMN $colIsScannedPdf INTEGER NOT NULL DEFAULT 0';

  static const String alterBooksAddOcrCompletedPages =
      'ALTER TABLE $tableBooks ADD COLUMN $colOcrCompletedPages INTEGER NOT NULL DEFAULT 0';

  static const List<String> createIndexStatements = <String>[
    'CREATE UNIQUE INDEX idx_text_segments_book_seq ON $tableTextSegments($colBookId, $colSequenceNo)',
    'CREATE INDEX idx_text_segments_book_page ON $tableTextSegments($colBookId, $colPageNumber)',
    'CREATE INDEX idx_reading_progress_last_opened ON $tableReadingProgress($colLastOpenedAt DESC)',
    'CREATE INDEX idx_bookmarks_book_created ON $tableBookmarks($colBookId, $colCreatedAt DESC)',
    'CREATE INDEX idx_books_created_at ON $tableBooks($colCreatedAt DESC)',
  ];

  /// Default row inserted into `user_settings` on fresh database creation.
  static Map<String, Object?> defaultSettingsSeedRow([DateTime? now]) {
    final UserSettings defaults = UserSettings.defaults(updatedAt: now);
    return <String, Object?>{
      colId: defaults.id,
      colAdaptivePacingEnabled: defaults.adaptivePacingEnabled ? 1 : 0,
      colBaseRate: defaults.baseRate,
      colSelectedVoice: defaults.selectedVoice,
      colPitch: defaults.pitch,
      colAppTheme: defaults.appTheme.storageValue,
      colReaderTheme: defaults.readerTheme.storageValue,
      colFontSize: defaults.fontSize,
      colAutoScrollEnabled: defaults.autoScrollEnabled ? 1 : 0,
      colAiAnalysisEnabled: defaults.aiAnalysisEnabled ? 1 : 0,
      colAiConsentAccepted: defaults.aiConsentAccepted ? 1 : 0,
      colUseGeminiTts: defaults.useGeminiTts ? 1 : 0,
      colGeminiVoiceName: defaults.geminiVoiceName,
      colReadFootnotesAloud: defaults.readFootnotesAloud ? 1 : 0,
      colNaturalOfflineProsody: defaults.naturalOfflineProsody ? 1 : 0,
      colUpdatedAt: defaults.updatedAt.toUtc().toIso8601String(),
    };
  }

  static String formatTimestamp(DateTime dt) => dt.toUtc().toIso8601String();

  static DateTime parseTimestamp(String iso) => DateTime.parse(iso).toUtc();

  /// Helper to validate storage values align with enum definitions.
  static const String defaultImportStatusValue = 'pending';
  static const String defaultMoodValue = 'unknown';
  static const String defaultSourceValue = 'fallback';
}
