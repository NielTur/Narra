import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narra/app/theme/app_theme.dart';
import 'package:narra/features/home/presentation/home_screen.dart';
import 'package:narra/features/library/domain/book.dart';
import 'package:narra/features/library/domain/book_with_progress.dart';
import 'package:narra/features/library/presentation/library_controller.dart';
import 'package:narra/features/library/presentation/library_screen.dart';
import 'package:narra/features/reader/domain/reading_progress.dart';

class _FixedLibraryController extends LibraryController {
  _FixedLibraryController(this._books);

  final List<BookWithProgress> _books;

  @override
  Future<List<BookWithProgress>> build() async => _books;
}

void main() {
  final DateTime now = DateTime.utc(2026, 12, 24, 12, 0, 0);

  final BookWithProgress textBook = BookWithProgress(
    book: Book(
      id: 'b-text',
      title: 'Petualangan Malam di Kota Pelabuhan Tua',
      author: 'Raka Pratama',
      sourceUri: 'content://sample/b-text.pdf',
      localPath: '/vault/books/b-text.pdf',
      fileName: 'petualangan_malam.pdf',
      fileSize: 102400,
      pageCount: 248,
      segmentCount: 512,
      importStatus: BookImportStatus.ready,
      createdAt: now,
      updatedAt: now,
    ),
    progress: ReadingProgress(
      id: 'p-text',
      bookId: 'b-text',
      currentPage: 1,
      currentSegmentIndex: 0,
      progressPercent: 0.0,
      lastOpenedAt: now,
      updatedAt: now,
    ),
  );

  final BookWithProgress scanZeroBook = BookWithProgress(
    book: Book(
      id: 'b-scan-0',
      title: 'Arsip Scan Koleksi Pribadi 308 Halaman',
      author: 'Anonim',
      sourceUri: 'content://sample/b-scan-0.pdf',
      localPath: '/vault/books/b-scan-0.pdf',
      fileName: 'arsip_scan_308.pdf',
      fileSize: 4200000,
      pageCount: 308,
      segmentCount: 0,
      isScannedPdf: true,
      ocrCompletedPages: 0,
      importStatus: BookImportStatus.ready,
      createdAt: now.add(const Duration(minutes: 5)),
      updatedAt: now.add(const Duration(minutes: 5)),
    ),
    progress: ReadingProgress(
      id: 'p-scan-0',
      bookId: 'b-scan-0',
      currentPage: 12,
      currentSegmentIndex: 0,
      progressPercent: 0.04,
      lastOpenedAt: now.add(const Duration(minutes: 10)),
      updatedAt: now.add(const Duration(minutes: 10)),
    ),
  );

  final BookWithProgress scanPartialBook = BookWithProgress(
    book: Book(
      id: 'b-scan-partial',
      title: 'Sisi Tergelap Surga (OCR Parsial)',
      author: 'Brian Khrisna',
      sourceUri: 'content://sample/b-scan-partial.pdf',
      localPath: '/vault/books/b-scan-partial.pdf',
      fileName: 'sisi_tergelap_surga.pdf',
      fileSize: 5100000,
      pageCount: 308,
      segmentCount: 92,
      isScannedPdf: true,
      ocrCompletedPages: 50,
      importStatus: BookImportStatus.ready,
      createdAt: now.add(const Duration(minutes: 2)),
      updatedAt: now.add(const Duration(minutes: 2)),
    ),
    progress: ReadingProgress(
      id: 'p-scan-partial',
      bookId: 'b-scan-partial',
      currentPage: 14,
      currentSegmentIndex: 20,
      progressPercent: 0.22,
      lastOpenedAt: now.add(const Duration(minutes: 8)),
      updatedAt: now.add(const Duration(minutes: 8)),
    ),
  );

  final BookWithProgress scanCompleteBook = BookWithProgress(
    book: Book(
      id: 'b-scan-100',
      title: 'Novel Klasik Selesai OCR',
      author: 'Nadia Tan',
      sourceUri: 'content://sample/b-scan-100.pdf',
      localPath: '/vault/books/b-scan-100.pdf',
      fileName: 'novel_klasik.pdf',
      fileSize: 3100000,
      pageCount: 120,
      segmentCount: 410,
      isScannedPdf: true,
      ocrCompletedPages: 120,
      importStatus: BookImportStatus.ready,
      createdAt: now.add(const Duration(minutes: 1)),
      updatedAt: now.add(const Duration(minutes: 1)),
    ),
    progress: ReadingProgress(
      id: 'p-scan-100',
      bookId: 'b-scan-100',
      currentPage: 40,
      currentSegmentIndex: 120,
      progressPercent: 0.33,
      lastOpenedAt: now.add(const Duration(minutes: 6)),
      updatedAt: now.add(const Duration(minutes: 6)),
    ),
  );

  final List<BookWithProgress> allBooks = <BookWithProgress>[
    scanZeroBook,
    scanPartialBook,
    scanCompleteBook,
    textBook,
  ];

  for (final Size viewport in const <Size>[Size(360, 640), Size(390, 844)]) {
    testWidgets(
      'LibraryScreen (list + grid) and HomeScreen render 0%, partial, 100% OCR & normal cards with zero overflow at ${viewport.width.toInt()}x${viewport.height.toInt()}',
      (WidgetTester tester) async {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final List<FlutterErrorDetails> errors = <FlutterErrorDetails>[];
        final FlutterExceptionHandler? originalOnError = FlutterError.onError;
        FlutterError.onError = (FlutterErrorDetails details) {
          errors.add(details);
          originalOnError?.call(details);
        };
        addTearDown(() => FlutterError.onError = originalOnError);

        // LibraryScreen List mode with 0%, partial, 100%, and normal books
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey<String>('lib-${viewport.width}'),
            overrides: <Override>[
              libraryControllerProvider.overrideWith(
                () => _FixedLibraryController(allBooks),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.dark,
              home: const LibraryScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('PDF Scan · 0%'), findsOneWidget);
        expect(find.text('Ekstrak OCR'), findsOneWidget);
        expect(find.text('OCR 50/308 hal (16%)'), findsOneWidget);
        expect(find.text('Lanjutkan OCR (16%)'), findsOneWidget);
        expect(find.text('OCR 100%'), findsOneWidget);
        expect(errors, isEmpty);

        // Switch to Grid view
        await tester.tap(find.byTooltip('Tampilan Grid'));
        await tester.pumpAndSettle();
        expect(find.text('PDF Scan · 0%'), findsOneWidget);
        expect(find.text('OCR 16%'), findsOneWidget);
        expect(find.text('OCR 100%'), findsOneWidget);
        expect(errors, isEmpty);

        // HomeScreen with 0% PDF Scan as Continue Reading
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey<String>('home-scan-0-${viewport.width}'),
            overrides: <Override>[
              libraryControllerProvider.overrideWith(
                () => _FixedLibraryController(allBooks),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.light,
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('PDF Scan · 0%'), findsWidgets);
        expect(find.text('Buka PDF'), findsOneWidget);
        expect(find.text('Ekstrak OCR'), findsOneWidget);
        expect(find.text('Dengarkan'), findsNothing);
        expect(errors, isEmpty);

        // HomeScreen with partial OCR book as Continue Reading
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey<String>('home-scan-partial-${viewport.width}'),
            overrides: <Override>[
              libraryControllerProvider.overrideWith(
                () => _FixedLibraryController(<BookWithProgress>[
                  scanPartialBook,
                  textBook,
                ]),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.dark,
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('OCR 50/308 hal (16%)'), findsOneWidget);
        expect(find.text('Lanjut Baca'), findsOneWidget);
        expect(find.text('Dengarkan'), findsOneWidget);
        expect(find.text('Lanjutkan OCR (16%)'), findsOneWidget);
        expect(errors, isEmpty);

        // HomeScreen with 100% OCR complete book -> hides resume action
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey<String>('home-scan-100-${viewport.width}'),
            overrides: <Override>[
              libraryControllerProvider.overrideWith(
                () => _FixedLibraryController(<BookWithProgress>[
                  scanCompleteBook,
                ]),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.dark,
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('OCR 100%'), findsWidgets);
        expect(find.text('Lanjut Baca'), findsOneWidget);
        expect(find.text('Dengarkan'), findsOneWidget);
        expect(find.textContaining('Lanjutkan OCR'), findsNothing);
        expect(find.text('Ekstrak OCR'), findsNothing);
        expect(errors, isEmpty);

        // HomeScreen with normal text book
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey<String>('home-text-${viewport.width}'),
            overrides: <Override>[
              libraryControllerProvider.overrideWith(
                () => _FixedLibraryController(<BookWithProgress>[textBook]),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.dark,
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Mulai Baca'), findsOneWidget);
        expect(find.text('Dengarkan'), findsOneWidget);
        expect(find.textContaining('PDF Scan'), findsNothing);
        expect(find.textContaining('OCR'), findsNothing);
        expect(errors, isEmpty);
      },
    );
  }
}
