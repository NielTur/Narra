import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:narra/app/app.dart';
import 'package:narra/app/router.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/book_dao.dart';
import 'package:narra/database/daos/segment_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/domain/playback_state.dart';
import 'package:narra/features/narration/presentation/narration_controller.dart';
import 'package:narra/features/reader/domain/text_segment.dart';
import 'package:narra/features/reader/presentation/reader_controller.dart';
import 'package:narra/features/reader/presentation/reader_screen.dart';
import 'package:narra/features/reader/presentation/widgets/reader_controls_bar.dart';
import 'package:narra/features/reader/presentation/widgets/reader_segment_tile.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeTtsAdapter implements TtsAdapter {
  VoidCallback? _onStart;

  final List<String> spokenTexts = <String>[];
  int stopCalls = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> setSpeechRate(double logicalRate) async {}

  @override
  Future<void> setPitch(double pitch) async {}

  @override
  Future<void> setVoice(String? voiceName) async {}

  @override
  Future<void> speak(String text) async {
    spokenTexts.add(text);
    _onStart?.call();
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<List<TtsVoiceInfo>> getAvailableVoices() async =>
      const <TtsVoiceInfo>[];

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

Future<void> _pumpIo(
  WidgetTester tester, {
  int rounds = 4,
  Duration step = const Duration(milliseconds: 60),
}) async {
  for (int i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(step));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  int maxAttempts = 40,
}) async {
  for (int i = 0; i < maxAttempts; i++) {
    if (predicate()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  sqfliteFfiInit();

  Future<({AppDatabase db, Book book, List<TextSegment> segments})>
  createSeededDb() async {
    final AppDatabase db = AppDatabase(
      databaseFactory: databaseFactoryFfi,
      inMemory: true,
    );
    await db.database;

    final DateTime now = DateTime.utc(2026, 12, 23, 10, 0);
    final Book book = Book(
      id: 'book-qa-1',
      title: 'Buku Uji Pembaca Kompak Dengan Judul Panjang',
      author: 'Penulis Uji',
      sourceUri: 'content://sample/book-qa-1.pdf',
      localPath: '/nonexistent/book-qa-1.pdf',
      fileName: 'book-qa-1.pdf',
      fileSize: 102400,
      pageCount: 3,
      segmentCount: 4,
      importStatus: BookImportStatus.ready,
      createdAt: now,
      updatedAt: now,
    );
    final List<TextSegment> segments = <TextSegment>[
      TextSegment(
        id: 'seg-0',
        bookId: book.id,
        sequenceNo: 0,
        pageNumber: 1,
        paragraphIndex: 0,
        content: 'Bab 1: Permulaan',
        charCount: 16,
        createdAt: now,
      ),
      TextSegment(
        id: 'seg-1',
        bookId: book.id,
        sequenceNo: 1,
        pageNumber: 1,
        paragraphIndex: 1,
        content: 'Hujan turun pelan membasahi jalan setapak menuju pelabuhan.',
        charCount: 59,
        createdAt: now,
      ),
      TextSegment(
        id: 'seg-2',
        bookId: book.id,
        sequenceNo: 2,
        pageNumber: 2,
        paragraphIndex: 0,
        content: 'Bab 2: Badai Malam',
        charCount: 18,
        createdAt: now,
      ),
      TextSegment(
        id: 'seg-3',
        bookId: book.id,
        sequenceNo: 3,
        pageNumber: 3,
        paragraphIndex: 0,
        content: 'Lampu mercusuar menyala terang menembus kabut tebal.',
        charCount: 52,
        createdAt: now,
      ),
    ];

    await BookDao(db).insertBook(book);
    await SegmentDao(db).insertSegmentsBatch(segments);
    return (db: db, book: book, segments: segments);
  }

  testWidgets(
    '360x640 ReaderScreen + Stop button + idle scroll sync + sheets render without overflow',
    (WidgetTester tester) async {
      final ({AppDatabase db, Book book, List<TextSegment> segments}) seeded =
          (await tester.runAsync(createSeededDb))!;
      final _FakeTtsAdapter fakeTts = _FakeTtsAdapter();

      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(seeded.db.close);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(seeded.db),
            ttsAdapterProvider.overrideWithValue(fakeTts),
          ],
          child: MaterialApp(
            home: ReaderScreen(bookId: seeded.book.id),
          ),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.byType(ReaderSegmentTile).evaluate().isNotEmpty,
      );
      await _pumpIo(tester);

      // Verify idle manual scroll position updates ReaderControlsBar readout
      // (not pinned to playback.currentIndex == 0 while TTS is idle).
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(ReaderScreen)),
      );
      container
          .read(readerControllerProvider(seeded.book.id).notifier)
          .updatePositionFromScroll(2);
      await tester.pump();
      expect(find.textContaining('Segmen 3/4'), findsOneWidget);

      // Next button while idle advances from manual position (index 2 -> 3)
      await tester.tap(find.byTooltip('Paragraf berikutnya'));
      await _pumpIo(tester);
      expect(find.textContaining('Segmen 4/4'), findsOneWidget);

      // Stop button is hidden while idle, appears when Play starts, and stops cleanly
      expect(find.byTooltip('Hentikan narasi'), findsNothing);

      final Finder playBtn = find.descendant(
        of: find.byType(ReaderControlsBar),
        matching: find.byIcon(Icons.play_arrow_rounded),
      );
      await tester.tap(playBtn);
      await _pumpUntil(
        tester,
        () => find.byTooltip('Hentikan narasi').evaluate().isNotEmpty,
      );
      expect(container.read(narrationControllerProvider).isPlaying, isTrue);

      await tester.tap(find.byTooltip('Hentikan narasi'));
      await _pumpUntil(
        tester,
        () =>
            container.read(narrationControllerProvider).status ==
            PlaybackStatus.stopped,
      );
      await tester.pump();
      expect(find.byTooltip('Hentikan narasi'), findsNothing);

      // Open Appearance, TOC, and Bookmark sheets at 360x640 (settle slide-in)
      await tester.tap(find.byTooltip('Tampilan & Ukuran Huruf'));
      await tester.pumpAndSettle();
      expect(find.text('Tampilan Baca'), findsOneWidget);
      await tester.tap(find.byTooltip('Tutup'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Daftar Isi & Halaman'));
      await tester.pumpAndSettle();
      expect(find.text('Daftar Isi'), findsOneWidget);
      await tester.tap(find.byTooltip('Tutup'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Bookmark (tahan untuk tandai cepat)'));
      await tester.pumpAndSettle();
      expect(find.text('Simpan Bookmark'), findsOneWidget);
      await tester.tap(find.byTooltip('Tutup'));
      await tester.pumpAndSettle();

      // Unmount tree before closing DB so dispose finishes cleanly.
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpIo(tester, rounds: 2);
    },
  );

  testWidgets(
    'missing book route renders dedicated not-found view and routes to /library; recreating router has unique GlobalKey',
    (WidgetTester tester) async {
      final ({AppDatabase db, Book book, List<TextSegment> segments}) seeded =
          (await tester.runAsync(createSeededDb))!;
      final _FakeTtsAdapter fakeTts = _FakeTtsAdapter();

      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(seeded.db.close);
      });

      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey<String>('scope-1'),
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(seeded.db),
            ttsAdapterProvider.overrideWithValue(fakeTts),
          ],
          child: const NarraApp(),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.text('NARRA').evaluate().isNotEmpty,
      );

      final ProviderContainer container1 = ProviderScope.containerOf(
        tester.element(find.byType(NarraApp)),
      );
      final GoRouter router1 = container1.read(appRouterProvider);
      router1.push('/reader/non-existent-book');
      await _pumpUntil(
        tester,
        () => find.text('Buku tidak ditemukan').evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Buku tidak ditemukan'), findsOneWidget);
      expect(find.text('Kembali ke Koleksi'), findsOneWidget);

      await tester.tap(find.text('Kembali ke Koleksi'));
      await _pumpUntil(
        tester,
        () => find.text('Koleksi').evaluate().isNotEmpty,
      );
      expect(find.text('Koleksi'), findsOneWidget);

      // Recreate fresh ProviderScope (simulated restart): unique rootNavigatorKey
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey<String>('scope-2'),
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(seeded.db),
            ttsAdapterProvider.overrideWithValue(fakeTts),
          ],
          child: const NarraApp(),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.text('NARRA').evaluate().isNotEmpty,
      );
      expect(find.text('NARRA'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpIo(tester, rounds: 2);
    },
  );

  test(
    'ReaderController.onDispose swallows FK errors cleanly when book is deleted while unsaved progress exists',
    () async {
      final ({AppDatabase db, Book book, List<TextSegment> segments}) seeded =
          await createSeededDb();
      final _FakeTtsAdapter fakeTts = _FakeTtsAdapter();
      addTearDown(seeded.db.close);

      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          appDatabaseProvider.overrideWithValue(seeded.db),
          ttsAdapterProvider.overrideWithValue(fakeTts),
        ],
      );

      final ReaderViewState loaded = await container.read(
        readerControllerProvider(seeded.book.id).future,
      );
      expect(loaded.book.id, seeded.book.id);

      // Trigger debounced unsaved position, then delete the book from DB before
      // disposing the container so FK constraint rejects saveProgress on dispose.
      container
          .read(readerControllerProvider(seeded.book.id).notifier)
          .updatePositionFromScroll(2);
      await BookDao(seeded.db).deleteBook(seeded.book.id);

      container.dispose();
      // Give async SQLite call a moment to settle with zero uncaught errors.
      await Future<void>.delayed(const Duration(milliseconds: 120));
    },
  );

  test(
    'invalidating an active ReaderController while listened does not throw ConcurrentModificationError',
    () async {
      final ({AppDatabase db, Book book, List<TextSegment> segments}) seeded =
          await createSeededDb();
      final _FakeTtsAdapter fakeTts = _FakeTtsAdapter();
      addTearDown(seeded.db.close);

      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          appDatabaseProvider.overrideWithValue(seeded.db),
          ttsAdapterProvider.overrideWithValue(fakeTts),
        ],
      );
      addTearDown(container.dispose);

      final ProviderSubscription<AsyncValue<ReaderViewState>> sub = container
          .listen(readerControllerProvider(seeded.book.id), (_, _) {});
      addTearDown(sub.close);

      final ReaderViewState first = await container.read(
        readerControllerProvider(seeded.book.id).future,
      );
      expect(first.segments.length, 4);

      // Mark unsaved scroll position, then invalidate (mirrors post-OCR reload)
      container
          .read(readerControllerProvider(seeded.book.id).notifier)
          .updatePositionFromScroll(2);

      expect(
        () => container.invalidate(readerControllerProvider(seeded.book.id)),
        returnsNormally,
      );

      final ReaderViewState reloaded = await container.read(
        readerControllerProvider(seeded.book.id).future,
      );
      expect(reloaded.book.id, seeded.book.id);
      expect(reloaded.segments.length, 4);
    },
  );
}
