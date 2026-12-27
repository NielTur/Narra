import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:narra/core/utils/text_segmenter.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/data/pdf_import_service.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';
import 'package:narra/features/library/presentation/library_controller.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/domain/playback_state.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _StubTtsAdapter implements TtsAdapter {
  int stopCalls = 0;
  VoidCallback? _onStart;

  @override
  Future<void> initialize() async {}

  @override
  Future<List<TtsVoiceInfo>> getAvailableVoices() async =>
      const <TtsVoiceInfo>[];

  @override
  Future<void> setSpeechRate(double logicalRate) async {}

  @override
  Future<void> setPitch(double pitch) async {}

  @override
  Future<void> setVoice(String? voiceName) async {}

  @override
  Future<void> speak(String text) async {
    _onStart?.call();
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> dispose() async {}

  @override
  void setOnStart(VoidCallback? callback) => _onStart = callback;

  @override
  void setOnComplete(VoidCallback? callback) {}

  @override
  void setOnCancel(VoidCallback? callback) {}

  @override
  void setOnError(TtsErrorCallback? callback) {}

  @override
  void setOnProgress(TtsProgressCallback? callback) {}

  @override
  void setOnAudioInterruption(VoidCallback? callback) {}
}

class _FakeExtractor implements PdfExtractor {
  @override
  Future<ExtractedPdfResult> extract(
    String localPdfPath, {
    PdfImportProgressCallback? onProgress,
  }) async {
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
      pages: <ExtractedPage>[
        ExtractedPage(
          pageNumber: 1,
          rawText: 'Halaman pertama memuat pembukaan cerita yang tenang dan hangat.',
        ),
        ExtractedPage(
          pageNumber: 2,
          rawText: 'Halaman kedua melanjutkan perjalanan sang tokoh utama menuju dermaga.',
        ),
      ],
      author: 'Siti Rahma',
    );
  }
}

class _FakePicker implements PdfFilePicker {
  PdfImportSource? nextSource;

  @override
  Future<PdfImportSource?> pickPdf() async => nextSource;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory tempRoot;
  late Directory vaultDir;
  late Directory externalDir;
  late AppDatabase appDb;
  late FileVaultService vaultService;
  late _StubTtsAdapter stubTts;
  late _FakePicker fakePicker;
  late ProviderContainer container;

  final Uint8List validPdfBytes = Uint8List.fromList(
    '%PDF-1.7\n1 0 obj\n<< /Type /Catalog >>\nendobj\n%%EOF\n'.codeUnits,
  );

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('narra_lib_ctrl_test_');
    vaultDir = Directory(p.join(tempRoot.path, 'vault'));
    externalDir = Directory(p.join(tempRoot.path, 'external'));
    await vaultDir.create(recursive: true);
    await externalDir.create(recursive: true);

    appDb = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      inMemory: true,
    );
    await appDb.database;

    vaultService = FileVaultService(supportDirectoryProvider: () async => vaultDir);
    stubTts = _StubTtsAdapter();
    fakePicker = _FakePicker();

    container = ProviderContainer(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(appDb),
        fileVaultServiceProvider.overrideWithValue(vaultService),
        pdfExtractorProvider.overrideWithValue(_FakeExtractor()),
        pdfFilePickerProvider.overrideWithValue(fakePicker),
        ttsAdapterProvider.overrideWithValue(stubTts),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await appDb.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('importPdf, progressRevisionProvider auto-refresh, and deleteBook stops active narration', () async {
    final File externalPdf = File(p.join(externalDir.path, 'kisah_senja.pdf'));
    await externalPdf.writeAsBytes(validPdfBytes, flush: true);

    fakePicker.nextSource = PdfImportSource(
      fileName: 'kisah_senja.pdf',
      sourceUri: externalPdf.uri.toString(),
      localSourcePath: externalPdf.path,
      knownFileSize: validPdfBytes.length,
      extension: 'pdf',
    );

    final List<BookWithProgress> initial = await container.read(
      libraryControllerProvider.future,
    );
    expect(initial, isEmpty);

    final List<PdfImportProgress?> observedProgress = <PdfImportProgress?>[];
    container.listen<PdfImportProgress?>(importProgressProvider, (_, next) {
      observedProgress.add(next);
    });

    final Book? imported = await container
        .read(libraryControllerProvider.notifier)
        .importPdf();
    expect(imported, isNotNull);
    expect(imported!.title, 'Kisah Senja');
    expect(container.read(importProgressProvider), isNull);
    expect(
      observedProgress.any((PdfImportProgress? p) => p != null && p.totalPages == 2),
      isTrue,
    );

    final List<BookWithProgress> afterImport = await container.read(
      libraryControllerProvider.future,
    );
    expect(afterImport.length, 1);
    expect(afterImport.single.progressPercent, 0.0);

    // Simulate Reader saving updated progress & bumping progressRevisionProvider.
    final DateTime later = DateTime.utc(2026, 12, 23, 15, 30, 0);
    await container.read(progressDaoProvider).upsertProgress(
      ReadingProgress(
        id: 'prog-updated',
        bookId: imported.id,
        currentPage: 2,
        currentSegmentIndex: 1,
        progressPercent: 0.75,
        lastOpenedAt: later,
        updatedAt: later,
      ),
    );
    container.read(progressRevisionProvider.notifier).state++;

    final List<BookWithProgress> afterProgressBump = await container.read(
      libraryControllerProvider.future,
    );
    expect(afterProgressBump.single.progressPercent, closeTo(0.75, 0.001));
    expect(afterProgressBump.single.currentPage, 2);

    // Load and play the book in NarrationController before deleting it.
    final List<TextSegment> segments = await container
        .read(segmentDaoProvider)
        .getSegmentsForBook(imported.id);
    await container
        .read(narrationControllerProvider.notifier)
        .loadBook(imported, segments, autoPlay: true);
    expect(container.read(narrationControllerProvider).book?.id, imported.id);
    expect(container.read(narrationControllerProvider).isPlaying, isTrue);

    final int stopsBeforeDelete = stubTts.stopCalls;
    await container
        .read(libraryControllerProvider.notifier)
        .deleteBook(imported.id);

    // Narration stopped & reset to idle, library empty, original PDF untouched.
    expect(stubTts.stopCalls, greaterThan(stopsBeforeDelete));
    expect(container.read(narrationControllerProvider).status, PlaybackStatus.idle);
    expect(container.read(narrationControllerProvider).book, isNull);
    expect(await container.read(libraryControllerProvider.future), isEmpty);
    expect(await externalPdf.exists(), isTrue);
  });
}
