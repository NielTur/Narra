import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:narra/app/app.dart';
import 'package:narra/app/router.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:narra/core/services/secure_storage_service.dart';
import 'package:narra/core/utils/text_segmenter.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/narration_metadata_dao.dart';
import 'package:narra/database/daos/progress_dao.dart';
import 'package:narra/database/daos/settings_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/data/pdf_import_service.dart';
import 'package:narra/features/library/data/pdf_ocr_service.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/data/gemini_tts_service.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/data/tts_providers.dart';
import 'package:narra/features/narration/domain/playback_state.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:narra/features/narration/presentation/now_playing_screen.dart';
import 'package:narra/features/narration/presentation/widgets/mini_player_bar.dart';
import 'package:narra/features/narration/presentation/widgets/mood_indicator_badge.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';
import 'package:narra/features/reader/presentation/reader_controller.dart';
import 'package:narra/features/reader/presentation/reader_screen.dart';
import 'package:narra/features/reader/presentation/widgets/bookmark_sheet.dart';
import 'package:narra/features/reader/presentation/widgets/reader_controls_bar.dart';
import 'package:narra/features/reader/presentation/widgets/reader_segment_tile.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:narra/features/settings/presentation/settings_controller.dart';
import 'package:narra/features/settings/presentation/settings_screen.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _IntegrationFakeTtsAdapter implements TtsAdapter {
  _IntegrationFakeTtsAdapter({
    this.failOnInit = false,
  });

  bool failOnInit;
  final List<TtsVoiceInfo> voices = const <TtsVoiceInfo>[
    TtsVoiceInfo(name: 'id-id-x-dfz-local', locale: 'id-ID'),
    TtsVoiceInfo(name: 'en-us-x-sfg-local', locale: 'en-US'),
  ];

  final List<String> spokenTexts = <String>[];
  final List<double> speechRates = <double>[];
  final List<double> pitches = <double>[];
  final List<String?> selectedVoices = <String?>[];
  int stopCount = 0;
  int activeSpeaks = 0;
  int maxConcurrentSpeaks = 0;

  VoidCallback? _onStart;
  VoidCallback? _onComplete;
  VoidCallback? _onCancel;
  TtsErrorCallback? _onError;
  TtsProgressCallback? _onProgress;

  @override
  Future<void> initialize() async {
    if (failOnInit) {
      throw const TtsException('Android TTS engine unavailable.');
    }
  }

  @override
  Future<List<TtsVoiceInfo>> getAvailableVoices() async => voices;

  @override
  Future<void> setSpeechRate(double logicalRate) async {
    speechRates.add(logicalRate);
  }

  @override
  Future<void> setPitch(double pitch) async {
    pitches.add(pitch);
  }

  @override
  Future<void> setVoice(String? voiceName) async {
    selectedVoices.add(voiceName);
  }

  @override
  Future<void> speak(String text) async {
    activeSpeaks++;
    if (activeSpeaks > maxConcurrentSpeaks) {
      maxConcurrentSpeaks = activeSpeaks;
    }
    spokenTexts.add(text);
    _onStart?.call();
  }

  @override
  Future<void> stop() async {
    stopCount++;
    activeSpeaks = 0;
    _onCancel?.call();
  }

  @override
  Future<void> dispose() async {
    activeSpeaks = 0;
  }

  @override
  void setOnStart(VoidCallback? callback) => _onStart = callback;

  @override
  void setOnComplete(VoidCallback? callback) => _onComplete = callback;

  @override
  void setOnCancel(VoidCallback? callback) => _onCancel = callback;

  @override
  void setOnError(TtsErrorCallback? callback) => _onError = callback;

  @override
  void setOnProgress(TtsProgressCallback? callback) => _onProgress = callback;

  @override
  void setOnAudioInterruption(VoidCallback? callback) {}

  void emitProgress(int start, int end, String word) {
    _onProgress?.call(start, end, word);
  }

  void emitComplete() {
    activeSpeaks = 0;
    _onComplete?.call();
  }

  void emitError(String message) {
    activeSpeaks = 0;
    _onError?.call(message);
  }
}

class _IntegrationFakeSecureStorage extends SecureStorageService {
  _IntegrationFakeSecureStorage() : super.inMemory();

  String? storedKey;

  @override
  Future<String?> getGeminiApiKey() async {
    final String? trimmed = storedKey?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  @override
  Future<void> setGeminiApiKey(String apiKey) async {
    final String trimmed = apiKey.trim();
    storedKey = trimmed.isEmpty ? null : trimmed;
  }

  @override
  Future<void> deleteGeminiApiKey() async {
    storedKey = null;
  }

  @override
  Future<bool> hasGeminiApiKey() async {
    final String? key = await getGeminiApiKey();
    return key != null && key.isNotEmpty;
  }
}

class _IntegrationFakePdfExtractor implements PdfExtractor {
  _IntegrationFakePdfExtractor({this.scannedWatermarkOnly = false});

  bool scannedWatermarkOnly;

  @override
  Future<ExtractedPdfResult> extract(
    String localPdfPath, {
    PdfImportProgressCallback? onProgress,
  }) async {
    if (scannedWatermarkOnly) {
      onProgress?.call(
        stage: 'Mengekstrak halaman 1 / 5...',
        currentPage: 1,
        totalPages: 5,
      );
      return const ExtractedPdfResult(
        pageCount: 5,
        pages: <ExtractedPage>[
          ExtractedPage(
            pageNumber: 1,
            rawText: 'tidak untuk diperjualbelikan koleksi pribadi',
          ),
          ExtractedPage(
            pageNumber: 2,
            rawText: 'Tidak Untuk Diperjualbelikan Koleksi Pribadi\n2',
          ),
          ExtractedPage(
            pageNumber: 3,
            rawText: 'tidak untuk diperjualbelikan koleksi pribadi\n- 3 -',
          ),
          ExtractedPage(
            pageNumber: 4,
            rawText: 'tidak untuk diperjualbelikan koleksi pribadi\nHalaman 4',
          ),
          ExtractedPage(
            pageNumber: 5,
            rawText: 'tidak untuk diperjualbelikan koleksi pribadi',
          ),
        ],
      );
    }

    onProgress?.call(
      stage: 'Mengekstrak halaman 1 / 2...',
      currentPage: 1,
      totalPages: 2,
    );
    onProgress?.call(
      stage: 'Mengekstrak halaman 2 / 2...',
      currentPage: 2,
      totalPages: 2,
    );
    return const ExtractedPdfResult(
      pageCount: 2,
      author: 'Raka Pratama',
      pages: <ExtractedPage>[
        ExtractedPage(
          pageNumber: 1,
          rawText:
              'Bab 1: Awal Perjalanan\n\n'
              'Pagi itu angin bertiup tenang di taman kota yang damai dan teduh.\n\n'
              'Dia berlari cepat, melompat menghindar dari ledakan yang menghantam jembatan!',
        ),
        ExtractedPage(
          pageNumber: 2,
          rawText:
              'Bab 2: Badai di Pelabuhan\n\n'
              'Air mata jatuh perlahan dalam kesedihan perpisahan yang penuh kenangan.',
        ),
      ],
    );
  }
}

class _IntegrationFakePdfFilePicker implements PdfFilePicker {
  PdfImportSource? nextSource;

  @override
  Future<PdfImportSource?> pickPdf() async => nextSource;
}

class _IntegrationFakeRenderSession implements PdfPageRenderSession {
  _IntegrationFakeRenderSession({
    required this.tempDir,
    required this.pageCount,
  });

  final Directory tempDir;
  @override
  final int pageCount;

  @override
  Future<String?> renderPageToTempPng(int pageNumber) async {
    final File file = File(p.join(tempDir.path, 'fake_ocr_p$pageNumber.png'));
    await file.writeAsBytes(const <int>[0x89, 0x50, 0x4E, 0x47], flush: true);
    return file.path;
  }

  @override
  Future<void> dispose() async {}
}

class _IntegrationFakePdfPageImageRenderer implements PdfPageImageRenderer {
  _IntegrationFakePdfPageImageRenderer({
    required this.tempDir,
  });

  final Directory tempDir;

  @override
  Future<PdfPageRenderSession> open(String localPdfPath) async {
    return _IntegrationFakeRenderSession(
      tempDir: tempDir,
      pageCount: 5,
    );
  }
}

class _IntegrationFakePageOcrEngine implements PageOcrEngine {
  @override
  Future<String> recognizeTextFromImageFile(String imagePath) async {
    final RegExpMatch? match = RegExp(r'_p(\d+)\.png$').firstMatch(imagePath);
    final int page = match != null ? int.parse(match.group(1)!) : 1;
    return switch (page) {
      1 =>
        'tidak untuk diperjualbelikan koleksi pribadi\n'
            'V\n'
            'V “Kita harus kembali,” Gared mendesak saat malam makin dingin.\n'
            '“Atos tuang?”¹ tanyanya pelan.\n'
            '¹ Sudah makan? (Bahasa Sunda)\n'
            '1',
      2 =>
        'Tidak Untuk Diperjualbelikan Koleksi Pribadi\n'
            'Hutan gelap membentang di balik tembok utara yang membeku.\n'
            '2',
      3 =>
        'tidak untuk diperjual belikan koleksi pribadi\n'
            'Angin utara menderu di antara pepohonan pinus yang sunyi.\n'
            '- 3 -',
      4 =>
        'tidak untuk diperjualbelikan koleksi pribadi\n'
            'Mereka melangkah cepat menyusuri jejak di atas salju tipis.\n'
            'Halaman 4',
      _ =>
        'tidak untuk diperjualbelikan koleksi pribadi\n'
            'Cahaya obor berkedip pelan menandai akhir perjalanan malam.\n'
            '5',
    };
  }

  @override
  Future<void> close() async {}
}

class _TestHarness {
  _TestHarness({
    required this.tempRoot,
    required this.vaultDir,
    required this.externalDir,
    required this.dbPath,
    required this.appDb,
    required this.vaultService,
    required this.secureStorage,
    required this.geminiTtsService,
    required this.tts,
    required this.extractor,
    required this.picker,
    required this.ocrRenderer,
    required this.ocrEngine,
    required this.samplePdfFile,
  });

  final Directory tempRoot;
  final Directory vaultDir;
  final Directory externalDir;
  final String? dbPath;
  AppDatabase appDb;
  final FileVaultService vaultService;
  final _IntegrationFakeSecureStorage secureStorage;
  final GeminiTtsService geminiTtsService;
  final _IntegrationFakeTtsAdapter tts;
  final _IntegrationFakePdfExtractor extractor;
  final _IntegrationFakePdfFilePicker picker;
  final _IntegrationFakePdfPageImageRenderer ocrRenderer;
  final _IntegrationFakePageOcrEngine ocrEngine;
  final File samplePdfFile;

  static final Uint8List validPdfBytes = Uint8List.fromList(
    '%PDF-1.7\n1 0 obj\n<< /Type /Catalog >>\nendobj\n%%EOF\n'.codeUnits,
  );

  static Future<_TestHarness> create({
    bool useDiskDb = false,
    bool scannedWatermarkOnly = false,
    bool failTtsOnInit = false,
  }) async {
    final Directory tempRoot = await Directory.systemTemp.createTemp(
      'narra_integration_test_',
    );
    final Directory vaultDir = Directory(p.join(tempRoot.path, 'vault'));
    final Directory externalDir = Directory(p.join(tempRoot.path, 'external'));
    final Directory cacheDir = Directory(p.join(tempRoot.path, 'cache'));
    final Directory ocrTempDir = Directory(p.join(tempRoot.path, 'ocr_tmp'));
    await vaultDir.create(recursive: true);
    await externalDir.create(recursive: true);
    await cacheDir.create(recursive: true);
    await ocrTempDir.create(recursive: true);

    final String? dbPath = useDiskDb
        ? p.join(tempRoot.path, 'narra_integration.db')
        : null;
    final AppDatabase appDb = useDiskDb
        ? AppDatabase(databaseFactory: databaseFactoryFfi, databasePath: dbPath)
        : AppDatabase(databaseFactory: databaseFactoryFfi, inMemory: true);
    await appDb.database;

    final File samplePdfFile = File(
      p.join(externalDir.path, 'petualangan_malam.pdf'),
    );
    await samplePdfFile.writeAsBytes(validPdfBytes, flush: true);

    final _IntegrationFakePdfFilePicker picker =
        _IntegrationFakePdfFilePicker()
          ..nextSource = PdfImportSource(
            fileName: 'petualangan_malam.pdf',
            sourceUri: samplePdfFile.uri.toString(),
            localSourcePath: samplePdfFile.path,
            knownFileSize: validPdfBytes.length,
            extension: 'pdf',
          );

    final _IntegrationFakeSecureStorage secureStorage =
        _IntegrationFakeSecureStorage();
    final GeminiTtsService geminiTtsService = GeminiTtsService(
      secureStorage: secureStorage,
      tempDirectoryProvider: () async => cacheDir,
    );

    return _TestHarness(
      tempRoot: tempRoot,
      vaultDir: vaultDir,
      externalDir: externalDir,
      dbPath: dbPath,
      appDb: appDb,
      vaultService: FileVaultService(
        supportDirectoryProvider: () async => vaultDir,
      ),
      secureStorage: secureStorage,
      geminiTtsService: geminiTtsService,
      tts: _IntegrationFakeTtsAdapter(failOnInit: failTtsOnInit),
      extractor: _IntegrationFakePdfExtractor(
        scannedWatermarkOnly: scannedWatermarkOnly,
      ),
      picker: picker,
      ocrRenderer: _IntegrationFakePdfPageImageRenderer(tempDir: ocrTempDir),
      ocrEngine: _IntegrationFakePageOcrEngine(),
      samplePdfFile: samplePdfFile,
    );
  }

  List<Override> buildOverrides() => <Override>[
    appDatabaseProvider.overrideWithValue(appDb),
    fileVaultServiceProvider.overrideWithValue(vaultService),
    secureStorageServiceProvider.overrideWithValue(secureStorage),
    geminiTtsServiceProvider.overrideWithValue(geminiTtsService),
    geminiConnectionHttpClientProvider.overrideWithValue(
      MockClient((http.Request request) async {
        return http.Response('{"name":"models/gemini-2.5-flash"}', 200);
      }),
    ),
    pdfExtractorProvider.overrideWithValue(extractor),
    pdfFilePickerProvider.overrideWithValue(picker),
    pdfPageImageRendererProvider.overrideWithValue(ocrRenderer),
    pageOcrEngineProvider.overrideWithValue(ocrEngine),
    ttsAdapterProvider.overrideWithValue(tts),
  ];

  Future<void> reopenDiskDb() async {
    assert(dbPath != null, 'reopenDiskDb requires useDiskDb: true');
    await appDb.close();
    appDb = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      databasePath: dbPath,
    );
    await appDb.database;
  }

  Future<void> dispose() async {
    geminiTtsService.dispose();
    await appDb.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  }
}

/// Pumps widget frames while advancing real wall-clock async I/O (needed for
/// `sqflite_common_ffi` isolate calls inside `testWidgets`).
Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 6),
}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      break;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 30));
  }
  await tester.pump();
}

Future<void> pumpForAsyncIo(WidgetTester tester, {int ticks = 8}) async {
  for (int i = 0; i < ticks; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 30));
  }
}

/// Waits for a pushed route widget (such as [ReaderScreen] or
/// [NowPlayingScreen]) to finish its exit animation and unmount completely.
Future<void> waitForRouteToClose(WidgetTester tester, Type routeWidgetType) async {
  await pumpUntil(
    tester,
    () => find.byType(routeWidgetType).evaluate().isEmpty,
  );
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> settleOverlayTransition(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _pumpNarraApp(
  WidgetTester tester,
  _TestHarness harness, {
  Size viewportSize = const Size(390, 844),
  Key? scopeKey,
}) async {
  tester.view.physicalSize = viewportSize;
  tester.view.devicePixelRatio = 1.0;

  await tester.pumpWidget(
    ProviderScope(
      key: scopeKey,
      overrides: harness.buildOverrides(),
      child: const NarraApp(),
    ),
  );
  await pumpForAsyncIo(tester);
}

Future<void> unmountAppCleanly(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await pumpForAsyncIo(tester, ticks: 6);
  // Advance FakeAsync past any debounced Reader save timer (650ms).
  await tester.pump(const Duration(milliseconds: 800));
}

Future<void> importSampleBookViaLibrary(WidgetTester tester) async {
  await tester.tap(find.text('Library'));
  await pumpUntil(
    tester,
    () => find.text('Impor PDF Pertama').evaluate().isNotEmpty,
  );

  await tester.tap(find.text('Impor PDF Pertama'));
  await pumpUntil(
    tester,
    () => find.text('Petualangan Malam').evaluate().isNotEmpty,
  );
  await tester.pump(const Duration(milliseconds: 200));
}

Finder readerPlayIcon() => find.descendant(
  of: find.byType(ReaderControlsBar),
  matching: find.byIcon(Icons.play_arrow_rounded),
);

Finder readerPauseIcon() => find.descendant(
  of: find.byType(ReaderControlsBar),
  matching: find.byIcon(Icons.pause_rounded),
);

Finder readerStopButton() => find.descendant(
  of: find.byType(ReaderControlsBar),
  matching: find.byTooltip('Hentikan narasi'),
);

Finder miniPlayerStopButton() => find.descendant(
  of: find.byType(MiniPlayerBar),
  matching: find.byTooltip('Hentikan narasi'),
);

void main() {
  sqfliteFfiInit();

  testWidgets(
    'a) Cold start empty state -> Library -> Import PDF -> appears in Library (search + grid) & Home',
    (WidgetTester tester) async {
      final _TestHarness harness = (await tester.runAsync(
        () => _TestHarness.create(),
      ))!;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(harness.dispose);
      });

      await _pumpNarraApp(tester, harness);

      // Home empty state
      await pumpUntil(
        tester,
        () => find.text('Mulai Ruang Baca Anda').evaluate().isNotEmpty,
      );
      expect(find.text('Mulai Ruang Baca Anda'), findsOneWidget);
      expect(find.text('Impor PDF Pertama'), findsOneWidget);
      expect(find.textContaining('Local-first'), findsOneWidget);

      // Navigate to Library -> empty state -> import PDF
      await importSampleBookViaLibrary(tester);

      expect(find.text('Petualangan Malam'), findsOneWidget);
      expect(find.text('Raka Pratama'), findsOneWidget);

      // Test live search filtering
      await tester.enterText(find.byType(TextField), 'Tidak Ada Buku');
      await tester.pump();
      expect(find.text('Buku tidak ditemukan'), findsOneWidget);

      await tester.tap(find.text('Hapus Pencarian'));
      await tester.pump();
      expect(find.text('Petualangan Malam'), findsOneWidget);

      // Toggle Grid view and back to List view without overflow
      await tester.tap(find.byTooltip('Tampilan Grid'));
      await tester.pumpAndSettle();
      expect(find.text('Petualangan Malam'), findsWidgets);

      await tester.tap(find.byTooltip('Tampilan Daftar'));
      await tester.pumpAndSettle();

      // Navigate back to Home -> Continue Reading, Recently Added, Library Summary
      await tester.tap(find.text('Home'));
      await pumpUntil(
        tester,
        () => find.text('Baru Ditambahkan').evaluate().isNotEmpty,
      );
      expect(find.text('Mulai Baca'), findsOneWidget);
      expect(find.text('Dengarkan'), findsOneWidget);
      expect(find.text('Baru Ditambahkan'), findsOneWidget);
      expect(find.text('Ringkasan Koleksi'), findsOneWidget);

      await unmountAppCleanly(tester);
    },
  );

  testWidgets(
    'b) Reader text segments -> Play -> highlight + word highlight -> Pause -> Resume -> Next/Prev -> Stop (Reader & MiniPlayerBar)',
    (WidgetTester tester) async {
      final _TestHarness harness = (await tester.runAsync(
        () => _TestHarness.create(),
      ))!;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(harness.dispose);
      });

      await _pumpNarraApp(tester, harness);
      await importSampleBookViaLibrary(tester);

      // Open book in Reader from Library
      await tester.tap(find.text('Petualangan Malam'));
      await pumpUntil(
        tester,
        () => find.byType(ReaderSegmentTile).evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Bab 1: Awal Perjalanan'), findsOneWidget);
      expect(
        find.textContaining('Pagi itu angin bertiup tenang'),
        findsOneWidget,
      );

      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(NarraApp)),
      );

      // Tap Play button in ReaderControlsBar
      await tester.tap(readerPlayIcon());
      await pumpUntil(
        tester,
        () => readerPauseIcon().evaluate().isNotEmpty,
      );

      expect(harness.tts.spokenTexts, isNotEmpty);
      expect(harness.tts.spokenTexts.first, 'Bab 1: Awal Perjalanan');
      expect(find.byType(MoodIndicatorBadge), findsOneWidget);

      // Emit word progress and verify active segment captures word highlight bounds
      harness.tts.emitProgress(4, 5, '1');
      await tester.pump();
      expect(
        container.read(narrationControllerProvider).activeWordStart,
        4,
      );
      expect(container.read(narrationControllerProvider).activeWordEnd, 5);

      // Pause from ReaderControlsBar
      await tester.tap(readerPauseIcon());
      await pumpUntil(
        tester,
        () => container.read(narrationControllerProvider).isPaused,
      );
      expect(readerPlayIcon(), findsOneWidget);

      // Resume from ReaderControlsBar -> speaks remaining substring from saved word offset
      await tester.tap(readerPlayIcon());
      await pumpUntil(
        tester,
        () => container.read(narrationControllerProvider).isPlaying,
      );
      expect(harness.tts.spokenTexts.last, '1: Awal Perjalanan');

      // Next paragraph
      await tester.tap(find.byTooltip('Paragraf berikutnya'));
      await pumpUntil(
        tester,
        () => container.read(narrationControllerProvider).currentIndex == 1,
      );
      expect(
        harness.tts.spokenTexts.last,
        contains('Pagi itu angin bertiup tenang'),
      );

      // Previous paragraph
      await tester.tap(find.byTooltip('Paragraf sebelumnya'));
      await pumpUntil(
        tester,
        () => container.read(narrationControllerProvider).currentIndex == 0,
      );

      // Stop directly from ReaderControlsBar
      expect(readerStopButton(), findsOneWidget);
      await tester.tap(readerStopButton());
      await pumpUntil(
        tester,
        () =>
            container.read(narrationControllerProvider).status ==
            PlaybackStatus.stopped,
      );

      // Start again and return to Library -> verify MiniPlayerBar is visible and can Stop
      await tester.tap(readerPlayIcon());
      await pumpUntil(
        tester,
        () => container.read(narrationControllerProvider).isPlaying,
      );

      await tester.tap(find.byTooltip('Kembali'));
      await waitForRouteToClose(tester, ReaderScreen);

      expect(miniPlayerStopButton(), findsOneWidget);
      await tester.tap(miniPlayerStopButton());
      await pumpUntil(
        tester,
        () =>
            container.read(narrationControllerProvider).status ==
            PlaybackStatus.stopped,
      );
      expect(miniPlayerStopButton(), findsNothing);

      await unmountAppCleanly(tester);
    },
  );

  testWidgets(
    'c) Toggle Bookmark -> Bookmark sheet -> jump to bookmarked segment + Chapter TOC + Reader Appearance',
    (WidgetTester tester) async {
      final _TestHarness harness = (await tester.runAsync(
        () => _TestHarness.create(),
      ))!;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(harness.dispose);
      });

      await _pumpNarraApp(tester, harness);
      await importSampleBookViaLibrary(tester);

      await tester.tap(find.text('Petualangan Malam'));
      await pumpUntil(
        tester,
        () => find.byType(ReaderSegmentTile).evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 350));

      // Tap segment 2 (action paragraph) to jump there
      await tester.tap(find.textContaining('Dia berlari cepat'));
      await pumpUntil(
        tester,
        () => find.textContaining('Segmen 3/5').evaluate().isNotEmpty,
      );

      // Open Bookmark sheet and save labeled bookmark
      await tester.tap(
        find.byTooltip('Bookmark (tahan untuk tandai cepat)'),
      );
      await pumpUntil(
        tester,
        () => find.text('Simpan Bookmark').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);

      final Finder bookmarkField = find.descendant(
        of: find.byType(BookmarkSheet),
        matching: find.byType(TextField),
      );
      await tester.enterText(bookmarkField, 'Adegan Aksi');
      await tester.tap(find.text('Simpan Bookmark'));
      await pumpUntil(
        tester,
        () => find.text('Hapus Bookmark Posisi Ini').evaluate().isNotEmpty,
      );
      expect(find.text('Adegan Aksi'), findsOneWidget);

      // Close Bookmark sheet
      await tester.tap(find.byTooltip('Tutup'));
      await tester.pumpAndSettle();

      // Jump back to segment 0 by tapping segment 0
      await tester.tap(find.text('Bab 1: Awal Perjalanan'));
      await pumpUntil(
        tester,
        () => find.textContaining('Segmen 1/5').evaluate().isNotEmpty,
      );

      // Re-open Bookmark sheet and tap saved bookmark to jump back to segment 2
      await tester.tap(
        find.byTooltip('Bookmark (tahan untuk tandai cepat)'),
      );
      await pumpUntil(
        tester,
        () => find.text('Adegan Aksi').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      await tester.tap(find.text('Adegan Aksi'));
      await pumpUntil(
        tester,
        () => find.textContaining('Segmen 3/5').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);

      // Open Chapter TOC and jump to Bab 2
      await tester.tap(find.byTooltip('Daftar Isi & Halaman'));
      await pumpUntil(
        tester,
        () => find.text('Daftar Isi').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      expect(find.text('Bab 2: Badai di Pelabuhan'), findsWidgets);
      await tester.tap(find.text('Bab 2: Badai di Pelabuhan').last);
      await pumpUntil(
        tester,
        () => find.textContaining('Segmen 4/5').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);

      // Open Appearance sheet -> switch to Sepia and increase font size
      await tester.tap(find.byTooltip('Tampilan & Ukuran Huruf'));
      await pumpUntil(
        tester,
        () => find.text('Tampilan Baca').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      await tester.tap(find.text('Sepia'));
      await tester.tap(find.byTooltip('Perbesar huruf'));
      await pumpForAsyncIo(tester);

      final UserSettings savedSettings = (await tester.runAsync(
        () => SettingsDao(harness.appDb).getSettings(),
      ))!;
      expect(savedSettings.readerTheme, ReaderThemeMode.sepia);
      expect(savedSettings.fontSize, 19.0);

      await tester.tap(find.byTooltip('Tutup'));
      await tester.pumpAndSettle();

      await unmountAppCleanly(tester);
    },
  );

  testWidgets(
    'd) Change speed & toggle Adaptive Pacing -> Now Playing controls, mood badge & idle empty state',
    (WidgetTester tester) async {
      final _TestHarness harness = (await tester.runAsync(
        () => _TestHarness.create(),
      ))!;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(harness.dispose);
      });

      await _pumpNarraApp(tester, harness);

      // First verify opening /now-playing while idle renders graceful empty state
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(NarraApp)),
      );
      container.read(appRouterProvider).push('/now-playing');
      await pumpUntil(
        tester,
        () => find.text('Belum ada narasi aktif').evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Buka Library'), findsOneWidget);
      await tester.tap(find.text('Buka Library'));
      await waitForRouteToClose(tester, NowPlayingScreen);
      await pumpUntil(
        tester,
        () => find.text('Impor PDF Pertama').evaluate().isNotEmpty,
      );

      // Import book & open Reader
      await tester.tap(find.text('Impor PDF Pertama'));
      await pumpUntil(
        tester,
        () => find.text('Petualangan Malam').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Petualangan Malam'));
      await pumpUntil(
        tester,
        () => find.byType(ReaderSegmentTile).evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 350));

      // Jump to action segment and Play
      await tester.tap(find.textContaining('Dia berlari cepat'));
      await pumpUntil(
        tester,
        () => find.textContaining('Segmen 3/5').evaluate().isNotEmpty,
      );
      await tester.tap(readerPlayIcon());
      await pumpUntil(
        tester,
        () => container.read(narrationControllerProvider).isPlaying,
      );

      // Open Speed & Adaptive Pacing sheet
      await tester.tap(find.byTooltip('Kecepatan & Adaptive Pacing'));
      await pumpUntil(
        tester,
        () => find.text('Kecepatan & Adaptive Pacing').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);

      // Select 1.25x preset
      await tester.tap(find.text('1.25x'));
      await pumpForAsyncIo(tester);
      expect(
        container.read(narrationControllerProvider).baseRate,
        closeTo(1.25, 0.001),
      );

      // Toggle Adaptive Pacing OFF then back ON
      await tester.tap(find.byType(SwitchListTile));
      await pumpForAsyncIo(tester);
      expect(
        container.read(narrationControllerProvider).adaptivePacingEnabled,
        isFalse,
      );
      expect(
        container.read(narrationControllerProvider).effectiveRate,
        closeTo(1.25, 0.001),
      );

      await tester.tap(find.byType(SwitchListTile));
      await pumpForAsyncIo(tester);
      expect(
        container.read(narrationControllerProvider).adaptivePacingEnabled,
        isTrue,
      );

      // Dismiss Speed sheet
      Navigator.of(tester.element(find.text('Kecepatan & Adaptive Pacing')))
          .pop();
      await tester.pumpAndSettle();

      // Open Now Playing screen
      await tester.tap(find.byTooltip('Buka Now Playing'));
      await pumpUntil(
        tester,
        () => find.text('Now Playing').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);

      expect(find.text('Petualangan Malam'), findsWidgets);
      expect(find.byType(MoodIndicatorBadge), findsOneWidget);
      expect(find.text('Adaptive: Aktif'), findsOneWidget);

      // Toggle Adaptive Pacing chip from Now Playing
      await tester.ensureVisible(find.text('Adaptive: Aktif'));
      await tester.pump();
      await tester.tap(find.text('Adaptive: Aktif'));
      await pumpUntil(
        tester,
        () => find.text('Adaptive: Mati').evaluate().isNotEmpty,
      );

      // Stop playback from Now Playing
      await tester.ensureVisible(find.byTooltip('Hentikan'));
      await tester.pump();
      await tester.tap(find.byTooltip('Hentikan'));
      await pumpUntil(
        tester,
        () =>
            container.read(narrationControllerProvider).status ==
            PlaybackStatus.stopped,
      );

      await unmountAppCleanly(tester);
    },
  );

  testWidgets(
    'e & f) Settings theme/font/speed persistence + simulated cold app restart restores book, settings, and reading progress',
    (WidgetTester tester) async {
      final _TestHarness harness = (await tester.runAsync(
        () => _TestHarness.create(useDiskDb: true),
      ))!;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(harness.dispose);
      });

      await _pumpNarraApp(tester, harness, scopeKey: const ValueKey('session-1'));
      await importSampleBookViaLibrary(tester);

      // Open book in Reader, jump to segment 2 (index 2), and exit to persist
      await tester.tap(find.text('Petualangan Malam'));
      await pumpUntil(
        tester,
        () => find.byType(ReaderSegmentTile).evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 350));

      await tester.tap(find.textContaining('Dia berlari cepat'));
      await pumpUntil(
        tester,
        () => find.textContaining('Segmen 3/5').evaluate().isNotEmpty,
      );
      await tester.tap(find.byTooltip('Kembali'));
      await waitForRouteToClose(tester, ReaderScreen);

      // Navigate to Settings -> interact top-to-bottom so every control is
      // scrolled cleanly into the viewport before tapping/dragging.
      await tester.tap(find.text('Settings'));
      await pumpUntil(
        tester,
        () => find.text('Kecepatan Dasar Narasi').evaluate().isNotEmpty,
      );

      final Finder settingsScrollable = find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byWidgetPredicate(
          (Widget widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      final Finder sliders = find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byType(Slider),
      );

      // 1. Adjust Base Speed slider (near top of Settings)
      await tester.ensureVisible(sliders.first);
      await tester.pump();
      await tester.drag(sliders.first, const Offset(60, 0));
      await pumpForAsyncIo(tester);

      // 2. Select device voice via Voice Picker bottom sheet (friendly Wave 3 label)
      await tester.ensureVisible(find.text('Suara TTS Perangkat'));
      await tester.pump();
      await tester.tap(find.text('Suara TTS Perangkat'));
      await pumpUntil(
        tester,
        () => find.text('Pilih Suara TTS').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      await tester.tap(find.text('Bahasa Indonesia (Narator DFZ) · Lokal'));
      await pumpForAsyncIo(tester);
      await settleOverlayTransition(tester);
      expect(
        find.text('Bahasa Indonesia (Narator DFZ) · Lokal'),
        findsOneWidget,
      );

      // 3. Scroll to App Theme & select Light theme
      await tester.scrollUntilVisible(
        find.text('Light'),
        200,
        scrollable: settingsScrollable,
      );
      await tester.ensureVisible(find.text('Light'));
      await tester.pump();
      await tester.tap(find.text('Light'));
      await pumpForAsyncIo(tester);
      final MaterialApp appAfterLight = tester.widget<MaterialApp>(
        find.byType(MaterialApp),
      );
      expect(appAfterLight.themeMode, ThemeMode.light);

      // 4. Scroll to Reader Theme & select Sepia
      await tester.scrollUntilVisible(
        find.text('Sepia'),
        200,
        scrollable: settingsScrollable,
      );
      await tester.ensureVisible(find.text('Sepia'));
      await tester.pump();
      await tester.tap(find.text('Sepia'));
      await pumpForAsyncIo(tester);

      // 5. Scroll to Font Size slider & drag right
      await tester.scrollUntilVisible(
        find.text('Ukuran Teks Default'),
        200,
        scrollable: settingsScrollable,
      );
      await tester.ensureVisible(sliders.last);
      await tester.pump();
      await tester.drag(sliders.last, const Offset(50, 0));
      await pumpForAsyncIo(tester);

      // Verify Settings persisted to SQLite
      final UserSettings persistedBeforeRestart = (await tester.runAsync(
        () => SettingsDao(harness.appDb).getSettings(),
      ))!;
      expect(persistedBeforeRestart.appTheme, AppThemeMode.light);
      expect(persistedBeforeRestart.readerTheme, ReaderThemeMode.sepia);
      expect(persistedBeforeRestart.selectedVoice, 'id-id-x-dfz-local');
      expect(persistedBeforeRestart.baseRate, greaterThan(1.0));
      expect(persistedBeforeRestart.fontSize, greaterThan(18.0));

      // 6. Scroll to Clear Analysis Cache & execute
      await tester.scrollUntilVisible(
        find.text('Hapus Cache Analisis Pacing'),
        250,
        scrollable: settingsScrollable,
      );
      await tester.ensureVisible(find.text('Hapus Cache Analisis Pacing'));
      await tester.pump();
      await tester.tap(find.text('Hapus Cache Analisis Pacing'));
      await pumpUntil(
        tester,
        () => find.text('Hapus Cache Analisis?').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      await tester.tap(find.text('Hapus Cache'));
      await pumpUntil(
        tester,
        () => find.textContaining('Berhasil menghapus').evaluate().isNotEmpty,
      );
      expect(find.textContaining('Berhasil menghapus'), findsOneWidget);

      final String importedBookId = (await tester.runAsync(
        () => BookDao(harness.appDb).getAllBooks(),
      ))!.single.id;
      // Clearing cache deleted all 5 prior entries; NarrationController then
      // reactively recomputes only the active window starting at index 2 (3 rows).
      final Map<String, dynamic> remainingMeta = (await tester.runAsync(
        () => NarrationMetadataDao(harness.appDb).getAllForBook(importedBookId),
      ))!;
      expect(remainingMeta.length, lessThan(5));

      final double expectedBaseRate = persistedBeforeRestart.baseRate;
      final double expectedFontSize = persistedBeforeRestart.fontSize;

      // === SIMULATE COLD APP RESTART ===
      await unmountAppCleanly(tester);
      await tester.runAsync(harness.reopenDiskDb);

      await _pumpNarraApp(tester, harness, scopeKey: const ValueKey('session-2'));

      // Verify persisted theme survived cold restart
      await pumpUntil(
        tester,
        () =>
            tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode ==
            ThemeMode.light,
      );
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.light,
      );

      // Verify imported book & Continue Reading card survived cold restart
      await pumpUntil(
        tester,
        () => find.text('Petualangan Malam').evaluate().isNotEmpty,
      );
      expect(find.text('Lanjut Baca'), findsOneWidget);

      // Re-open book in Reader -> verify saved reading position (Segmen 3/5) restored!
      await tester.tap(find.text('Lanjut Baca'));
      await pumpUntil(
        tester,
        () => find.textContaining('Segmen 3/5').evaluate().isNotEmpty,
      );
      expect(find.textContaining('Segmen 3/5'), findsOneWidget);

      // Verify persisted settings & progress in reopened DB
      final UserSettings restoredSettings = (await tester.runAsync(
        () => SettingsDao(harness.appDb).getSettings(),
      ))!;
      expect(restoredSettings.appTheme, AppThemeMode.light);
      expect(restoredSettings.readerTheme, ReaderThemeMode.sepia);
      expect(restoredSettings.baseRate, closeTo(expectedBaseRate, 0.001));
      expect(restoredSettings.fontSize, closeTo(expectedFontSize, 0.001));

      final ReadingProgress? restoredProgress =
          await tester.runAsync<ReadingProgress?>(
            () => ProgressDao(harness.appDb).getProgressForBook(importedBookId),
          );
      expect(restoredProgress?.currentSegmentIndex, 2);

      await unmountAppCleanly(tester);
    },
  );

  testWidgets(
    'g) Delete book from Library -> confirmation states original PDF untouched, book removed, active narration stops',
    (WidgetTester tester) async {
      final _TestHarness harness = (await tester.runAsync(
        () => _TestHarness.create(),
      ))!;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(harness.dispose);
      });

      await _pumpNarraApp(tester, harness);
      await importSampleBookViaLibrary(tester);

      // Start playback on the book, then return to Library with MiniPlayerBar active
      await tester.tap(find.text('Petualangan Malam'));
      await pumpUntil(
        tester,
        () => find.byType(ReaderSegmentTile).evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 350));

      await tester.tap(readerPlayIcon());
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(NarraApp)),
      );
      await pumpUntil(
        tester,
        () => container.read(narrationControllerProvider).isPlaying,
      );
      await tester.tap(find.byTooltip('Kembali'));
      await waitForRouteToClose(tester, ReaderScreen);
      expect(miniPlayerStopButton(), findsOneWidget);

      // Open book context menu -> tap "Hapus dari Koleksi"
      await tester.tap(find.byTooltip('Opsi buku'));
      await pumpUntil(
        tester,
        () => find.text('Hapus dari Koleksi').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      await tester.tap(find.text('Hapus dari Koleksi'));
      await pumpUntil(
        tester,
        () => find.text('Hapus dari Koleksi NARRA?').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);

      // Verify explicit guarantee that original source PDF is NOT deleted
      expect(
        find.textContaining(
          'File PDF asli di penyimpanan perangkat Anda TIDAK akan dihapus.',
        ),
        findsOneWidget,
      );

      // Confirm deletion
      await tester.tap(
        find.widgetWithText(FilledButton, 'Hapus dari Koleksi'),
      );
      await pumpUntil(
        tester,
        () => find.text('Koleksi masih kosong').evaluate().isNotEmpty,
      );

      // Active narration stopped, MiniPlayerBar collapsed, original PDF untouched
      expect(
        container.read(narrationControllerProvider).status,
        PlaybackStatus.idle,
      );
      expect(miniPlayerStopButton(), findsNothing);
      final bool externalStillExists = (await tester.runAsync(
        () => harness.samplePdfFile.exists(),
      ))!;
      expect(externalStillExists, isTrue);

      await unmountAppCleanly(tester);
    },
  );

  testWidgets(
    'h) Watermark-only scanned PDF -> scan dialog -> Reader PDF mode + OCR chip -> on-demand offline OCR strips watermark/page numbers, renders Catatan Kaki card & narrates footnote',
    (WidgetTester tester) async {
      final _TestHarness harness = (await tester.runAsync(
        () => _TestHarness.create(scannedWatermarkOnly: true),
      ))!;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(harness.dispose);
      });

      await _pumpNarraApp(tester, harness);

      await tester.tap(find.text('Library'));
      await pumpUntil(
        tester,
        () => find.text('Impor PDF Pertama').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Impor PDF Pertama'));

      // Scan-only PDF import shows explicit Wave 2 dialog with Offline OCR & PDF Page Mode buttons
      await pumpUntil(
        tester,
        () => find.text('PDF Hasil Scan Disimpan').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      expect(find.textContaining('watermark berulang'), findsOneWidget);
      expect(find.text('Ekstrak Teks (OCR Offline)'), findsOneWidget);
      expect(find.text('Buka Mode Halaman PDF'), findsOneWidget);

      await tester.tap(find.text('Tutup'));
      await tester.pumpAndSettle();

      // Saved cleanly with segmentCount == 0, PDF Scan badge, and vault file preserved
      expect(find.text('Petualangan Malam'), findsOneWidget);
      expect(find.text('PDF Scan · 0%'), findsOneWidget);

      final List<Book> books = (await tester.runAsync(
        () => BookDao(harness.appDb).getAllBooks(),
      ))!;
      expect(books, hasLength(1));
      final Book scanBook = books.single;
      expect(scanBook.segmentCount, 0);
      expect(scanBook.pageCount, 5);
      final bool vaultExists = (await tester.runAsync(
        () => File(scanBook.localPath).exists(),
      ))!;
      expect(vaultExists, isTrue);

      // Home Continue Reading card shows 'Buka PDF' instead of non-working 'Dengarkan'
      await tester.tap(find.text('Home'));
      await pumpUntil(
        tester,
        () => find.text('Buka PDF').evaluate().isNotEmpty,
      );
      expect(find.text('Dengarkan'), findsNothing);

      // Temporarily move dummy vault file while ReaderPdfView mounts in headless
      // widget test (avoiding native PDFium DLL load), then restore right before OCR.
      final String backupPath = '${scanBook.localPath}.bak';
      await tester.runAsync(() => File(scanBook.localPath).rename(backupPath));

      await tester.tap(find.text('Buka PDF'));
      await pumpUntil(
        tester,
        () => find.byType(ReaderControlsBar).evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);

      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(NarraApp)),
      );
      final ReaderViewState readerState = container
          .read(readerControllerProvider(scanBook.id))
          .requireValue;
      expect(readerState.viewMode, ReaderViewMode.pdfPage);
      expect(harness.tts.spokenTexts, isEmpty);

      // Honest PDF-scan footer with 'OCR' chip and zero dead TTS transport buttons
      expect(find.text('Mode Halaman PDF · Hal. 1 / 5'), findsOneWidget);
      expect(
        find.byTooltip('Ekstrak teks dengan OCR offline'),
        findsOneWidget,
      );
      expect(readerPlayIcon(), findsNothing);

      // Switching to Mode Teks shows Offline OCR CTA + PDF Mode CTA
      await tester.tap(find.text('Mode Teks'));
      await tester.pumpAndSettle();
      expect(find.text('Ekstrak Teks (OCR Offline)'), findsOneWidget);
      expect(find.text('Buka Mode Halaman PDF'), findsOneWidget);

      // Restore vault PDF file and execute on-demand offline OCR right from Reader!
      await tester.runAsync(() => File(backupPath).rename(scanBook.localPath));

      await tester.tap(find.text('Ekstrak Teks (OCR Offline)'));
      await pumpUntil(
        tester,
        () =>
            find.byType(ReaderSegmentTile).evaluate().isNotEmpty &&
            find.textContaining('OCR selesai:').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);

      // Verify watermark & Roman/Arabic page numbers were stripped cleanly!
      expect(
        find.textContaining('tidak untuk diperjualbelikan'),
        findsNothing,
      );
      expect(
        find.textContaining('“Kita harus kembali,” Gared mendesak'),
        findsOneWidget,
      );
      expect(find.textContaining('V “Kita harus kembali,”'), findsNothing);

      // Verify footnote rendered as distinct 'Catatan Kaki' card!
      expect(find.text('Catatan Kaki'), findsOneWidget);
      expect(
        find.textContaining('Sudah makan? (Bahasa Sunda)'),
        findsOneWidget,
      );

      // Verify OCR summary SnackBar appeared, then dismiss it so Play button is unobstructed
      expect(find.textContaining('OCR selesai:'), findsOneWidget);
      ScaffoldMessenger.of(
        tester.element(find.byType(ReaderScreen)),
      ).clearSnackBars();
      await tester.pumpAndSettle();

      // Verify TTS Play works immediately after OCR and narrates footnote with "Catatan kaki: " lead-in!
      await tester.tap(readerPlayIcon());
      await pumpUntil(
        tester,
        () => container.read(narrationControllerProvider).isPlaying,
      );
      expect(
        harness.tts.spokenTexts.first,
        contains('Kita harus kembali'),
      );

      // Tap the Catatan Kaki footnote segment to jump & narrate it
      await tester.tap(find.textContaining('Sudah makan? (Bahasa Sunda)'));
      await pumpUntil(
        tester,
        () => harness.tts.spokenTexts.any(
          (String s) => s.contains('Catatan kaki: Sudah makan? (Bahasa Sunda)'),
        ),
      );
      expect(
        harness.tts.spokenTexts.last,
        'Catatan kaki: Sudah makan? (Bahasa Sunda)',
      );

      await unmountAppCleanly(tester);
    },
  );

  testWidgets(
    'i) TTS engine error transitions gracefully to error UI and recovers on retry without crash',
    (WidgetTester tester) async {
      final _TestHarness harness = (await tester.runAsync(
        () => _TestHarness.create(failTtsOnInit: true),
      ))!;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(harness.dispose);
      });

      await _pumpNarraApp(tester, harness);
      await importSampleBookViaLibrary(tester);

      await tester.tap(find.text('Petualangan Malam'));
      await pumpUntil(
        tester,
        () => find.byType(ReaderSegmentTile).evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 350));

      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(NarraApp)),
      );

      // Press Play while TTS is unavailable -> graceful error state & SnackBar
      await tester.tap(readerPlayIcon());
      await pumpUntil(
        tester,
        () =>
            container.read(narrationControllerProvider).status ==
            PlaybackStatus.error,
      );
      expect(
        container.read(narrationControllerProvider).errorMessage,
        contains('Text-to-Speech'),
      );

      // Open Now Playing -> verify error banner + retry action recovers cleanly
      await tester.tap(find.byTooltip('Buka Now Playing'));
      await pumpUntil(
        tester,
        () => find.text('Kendala Narasi TTS').evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Coba Lagi'), findsOneWidget);

      // Restore TTS availability and press Coba Lagi
      harness.tts.failOnInit = false;
      await tester.tap(find.text('Coba Lagi'));
      await pumpUntil(
        tester,
        () => container.read(narrationControllerProvider).isPlaying,
      );
      expect(find.text('Kendala Narasi TTS'), findsNothing);

      await unmountAppCleanly(tester);
    },
  );

  testWidgets(
    'j) Compact Android viewport (360x640) renders all screens & sheets without RenderFlex overflow + missing book route is safe',
    (WidgetTester tester) async {
      final _TestHarness harness = (await tester.runAsync(
        () => _TestHarness.create(),
      ))!;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(harness.dispose);
      });

      final List<FlutterErrorDetails> layoutErrors = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? originalOnError = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        layoutErrors.add(details);
        originalOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = originalOnError);

      await _pumpNarraApp(
        tester,
        harness,
        viewportSize: const Size(360, 640),
      );

      // Empty Home at 360x640
      await pumpUntil(
        tester,
        () => find.text('Mulai Ruang Baca Anda').evaluate().isNotEmpty,
      );

      // Import book -> Library List & Grid at 360x640
      await importSampleBookViaLibrary(tester);
      await tester.tap(find.byTooltip('Tampilan Grid'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Tampilan Daftar'));
      await tester.pumpAndSettle();

      // Populated Home at 360x640
      await tester.tap(find.text('Home'));
      await pumpUntil(
        tester,
        () => find.text('Mulai Baca').evaluate().isNotEmpty,
      );

      // Settings at 360x640 (including Gemini Natural TTS toggle, consent dialog, and voice picker)
      await tester.tap(find.text('Settings'));
      await pumpUntil(
        tester,
        () => find.text('Tema Aplikasi').evaluate().isNotEmpty,
      );

      final Finder compactSettingsScrollable = find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byWidgetPredicate(
          (Widget widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );

      // Verify Wave 2 'Bacakan Catatan Kaki (Footnote)' toggle renders & persists at 360x640
      await tester.scrollUntilVisible(
        find.byKey(const Key('read_footnotes_aloud_switch')),
        180,
        scrollable: compactSettingsScrollable,
      );
      await tester.ensureVisible(
        find.byKey(const Key('read_footnotes_aloud_switch')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Bacakan Catatan Kaki (Footnote)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('read_footnotes_aloud_switch')));
      await pumpForAsyncIo(tester);
      final UserSettings afterFootnoteToggle = (await tester.runAsync(
        () => SettingsDao(harness.appDb).getSettings(),
      ))!;
      expect(afterFootnoteToggle.readFootnotesAloud, isFalse);

      // Verify Wave 3 'Prosody Alami (Android TTS)' toggle renders & persists to DB v4 at 360x640
      await tester.scrollUntilVisible(
        find.byKey(const Key('natural_offline_prosody_switch')),
        180,
        scrollable: compactSettingsScrollable,
      );
      await tester.ensureVisible(
        find.byKey(const Key('natural_offline_prosody_switch')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Prosody Alami (Android TTS)'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('natural_offline_prosody_switch')),
      );
      await pumpForAsyncIo(tester);
      final UserSettings afterProsodyToggle = (await tester.runAsync(
        () => SettingsDao(harness.appDb).getSettings(),
      ))!;
      expect(afterProsodyToggle.naturalOfflineProsody, isFalse);

      // Verify Wave 3 friendly formatted TTS voice picker & preview row at 360x640
      await tester.scrollUntilVisible(
        find.text('Suara TTS Perangkat'),
        180,
        scrollable: compactSettingsScrollable,
      );
      await tester.ensureVisible(find.text('Suara TTS Perangkat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Suara TTS Perangkat'));
      await pumpUntil(
        tester,
        () => find.text('Pilih Suara TTS').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      expect(
        find.text('Bahasa Indonesia (Narator DFZ) · Lokal'),
        findsOneWidget,
      );
      await tester.tap(find.text('Bahasa Indonesia (Narator DFZ) · Lokal'));
      await pumpForAsyncIo(tester);
      await settleOverlayTransition(tester);
      expect(
        find.text('Bahasa Indonesia (Narator DFZ) · Lokal'),
        findsOneWidget,
      );

      await tester.scrollUntilVisible(
        find.byKey(const Key('gemini_tts_switch')),
        220,
        scrollable: compactSettingsScrollable,
      );
      await tester.ensureVisible(find.byKey(const Key('gemini_tts_switch')));
      await tester.pumpAndSettle();

      // Enforces privacy consent dialog before enabling Gemini Natural TTS
      await tester.tap(find.byKey(const Key('gemini_tts_switch')));
      await pumpUntil(
        tester,
        () => find.text('Persetujuan Analisis AI (Gemini)').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      await tester.tap(find.text('Batal'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(find.byKey(const Key('gemini_tts_switch')))
            .value,
        isFalse,
      );

      // Accept consent -> enables Gemini TTS & displays missing-key offline guidance
      await tester.tap(find.byKey(const Key('gemini_tts_switch')));
      await pumpUntil(
        tester,
        () => find.text('Persetujuan Analisis AI (Gemini)').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      await tester.tap(find.text('Setuju & Aktifkan'));
      await pumpForAsyncIo(tester);
      expect(
        tester
            .widget<SwitchListTile>(find.byKey(const Key('gemini_tts_switch')))
            .value,
        isTrue,
      );
      expect(find.textContaining('API key belum tersimpan'), findsOneWidget);

      // Open Gemini voice character selector at 360x640 and pick 'Charon'
      await tester.scrollUntilVisible(
        find.byKey(const Key('gemini_voice_picker_tile')),
        200,
        scrollable: compactSettingsScrollable,
      );
      await tester.ensureVisible(
        find.byKey(const Key('gemini_voice_picker_tile')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('gemini_voice_picker_tile')));
      await pumpUntil(
        tester,
        () => find.text('Pilih Karakter Suara Gemini').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      await tester.ensureVisible(find.text('Charon'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Charon'));
      await pumpForAsyncIo(tester);
      await settleOverlayTransition(tester);

      final UserSettings geminiSettings = (await tester.runAsync(
        () => SettingsDao(harness.appDb).getSettings(),
      ))!;
      expect(geminiSettings.useGeminiTts, isTrue);
      expect(geminiSettings.aiConsentAccepted, isTrue);
      expect(geminiSettings.geminiVoiceName, 'Charon');

      // Verify Google AI Studio free API key guidance hint at 360x640
      await tester.scrollUntilVisible(
        find.byKey(const Key('ai_api_key_guide')),
        200,
        scrollable: compactSettingsScrollable,
      );
      await tester.ensureVisible(find.byKey(const Key('ai_api_key_guide')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('aistudio.google.com/apikey'),
        findsOneWidget,
      );

      // Verify Wave 3 masked saved API key box + PIN-gated eye reveal + Gemini Connection Test at 360x640
      const String sampleSecretKey = 'AIzaSyIntegrationTestKey9876wxyz';
      await tester.ensureVisible(find.byKey(const Key('ai_api_key_field')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('ai_api_key_field')),
        sampleSecretKey,
      );
      await tester.ensureVisible(
        find.byKey(const Key('ai_api_key_save_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ai_api_key_save_button')));
      await pumpUntil(
        tester,
        () => find.byKey(const Key('saved_api_key_box')).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      // Saved key displays masked preview rather than blank input
      expect(find.text('AIza••••••••••wxyz'), findsOneWidget);

      // Tapping eye button before PIN exists opens 'Buat Kata Sandi / PIN Privasi'
      await tester.ensureVisible(
        find.byKey(const Key('saved_api_key_eye_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('saved_api_key_eye_button')));
      await pumpUntil(
        tester,
        () => find.text('Buat Kata Sandi / PIN Privasi').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      await tester.enterText(find.byKey(const Key('create_pin_field')), '4321');
      await tester.enterText(
        find.byKey(const Key('confirm_pin_field')),
        '4321',
      );
      await tester.tap(find.byKey(const Key('create_pin_submit_button')));
      await pumpUntil(
        tester,
        () => find.text(sampleSecretKey).evaluate().isNotEmpty,
      );
      expect(find.text(sampleSecretKey), findsOneWidget);

      // Hide again -> re-tap eye -> requires PIN verification
      await tester.tap(find.byKey(const Key('saved_api_key_eye_button')));
      await tester.pumpAndSettle();
      expect(find.text('AIza••••••••••wxyz'), findsOneWidget);

      await tester.tap(find.byKey(const Key('saved_api_key_eye_button')));
      await pumpUntil(
        tester,
        () => find.text('Masukkan Kata Sandi / PIN').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      await tester.enterText(find.byKey(const Key('verify_pin_field')), '4321');
      await tester.tap(find.byKey(const Key('verify_pin_submit_button')));
      await pumpUntil(
        tester,
        () => find.text(sampleSecretKey).evaluate().isNotEmpty,
      );
      // Hide again so auto-hide timer is cancelled cleanly
      await tester.tap(find.byKey(const Key('saved_api_key_eye_button')));
      await tester.pumpAndSettle();

      // Run 'Uji Koneksi Gemini' -> verifies inline status banner renders cleanly at 360x640
      await tester.ensureVisible(
        find.byKey(const Key('ai_test_connection_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ai_test_connection_button')));
      await pumpUntil(
        tester,
        () =>
            find.byKey(const Key('ai_connection_result')).evaluate().isNotEmpty,
      );
      expect(find.byKey(const Key('ai_connection_result')), findsOneWidget);

      // Reader & sheets & Now Playing at 360x640
      await tester.tap(find.text('Home'));
      await pumpUntil(
        tester,
        () => find.text('Mulai Baca').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Mulai Baca'));
      await pumpUntil(
        tester,
        () => find.byType(ReaderSegmentTile).evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 350));

      // Open Speed sheet, Appearance sheet, TOC sheet, Bookmark sheet at 360x640
      await tester.tap(find.byTooltip('Kecepatan & Adaptive Pacing'));
      await pumpUntil(
        tester,
        () => find.text('Kecepatan & Adaptive Pacing').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      Navigator.of(tester.element(find.text('Kecepatan & Adaptive Pacing')))
          .pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Tampilan & Ukuran Huruf'));
      await pumpUntil(
        tester,
        () => find.text('Tampilan Baca').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      await tester.tap(find.byTooltip('Tutup'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Daftar Isi & Halaman'));
      await pumpUntil(
        tester,
        () => find.text('Daftar Isi').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      await tester.tap(find.byTooltip('Tutup'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Bookmark (tahan untuk tandai cepat)'));
      await pumpUntil(
        tester,
        () => find.text('Simpan Bookmark').evaluate().isNotEmpty,
      );
      await settleOverlayTransition(tester);
      await tester.tap(find.byTooltip('Tutup'));
      await tester.pumpAndSettle();

      await tester.tap(readerPlayIcon());
      await pumpForAsyncIo(tester);

      await tester.tap(find.byTooltip('Buka Now Playing'));
      await pumpUntil(
        tester,
        () => find.text('Now Playing').evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 350));

      // Edge case: navigate to /reader/deleted-book-id -> graceful book-not-found UI
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(NarraApp)),
      );
      container.read(appRouterProvider).push('/reader/deleted-book-id');
      await pumpUntil(
        tester,
        () => find.text('Buku tidak ditemukan').evaluate().isNotEmpty,
      );
      expect(find.text('Kembali ke Koleksi'), findsOneWidget);

      expect(layoutErrors, isEmpty);

      await unmountAppCleanly(tester);
    },
  );
}
