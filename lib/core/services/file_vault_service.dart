import 'dart:io';
import 'dart:typed_data';

import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/app_exception.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Result metadata returned after storing an imported PDF in app-private storage.
class VaultedPdfFile {
  const VaultedPdfFile({
    required this.localPath,
    required this.fileSize,
  });

  final String localPath;
  final int fileSize;
}

/// Manages app-private storage of imported PDFs (`books/<bookId>.pdf`) and
/// rendered cover thumbnails (`covers/<bookId>.png`) under
/// `ApplicationSupportDirectory`.
///
/// External user source files are NEVER modified or deleted by this service.
class FileVaultService {
  FileVaultService({
    Future<Directory> Function()? supportDirectoryProvider,
  }) : _supportDirectoryProvider =
           supportDirectoryProvider ?? getApplicationSupportDirectory;

  static const String booksDirectoryName = 'books';
  static const String coversDirectoryName = 'covers';
  static const String geminiAudioDirectoryName = 'gemini_audio';

  final Future<Directory> Function() _supportDirectoryProvider;

  Future<Directory> getVaultRoot() async {
    try {
      final Directory dir = await _supportDirectoryProvider();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (e, st) {
      throw StorageException(
        'Failed to access app support directory.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<Directory> _ensureSubdirectory(String name) async {
    final Directory root = await getVaultRoot();
    final Directory sub = Directory(p.join(root.path, name));
    if (!await sub.exists()) {
      await sub.create(recursive: true);
    }
    return sub;
  }

  String _sanitizeBookId(String bookId) {
    final String sanitized = bookId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    if (sanitized.isEmpty) {
      throw const StorageException('Book ID cannot be empty.');
    }
    return sanitized;
  }

  /// Target vault path for a book's private PDF copy.
  Future<String> pdfPathFor(String bookId) async {
    final Directory booksDir = await _ensureSubdirectory(booksDirectoryName);
    return p.join(booksDir.path, '${_sanitizeBookId(bookId)}.pdf');
  }

  /// Target vault path for a book's rendered PNG cover thumbnail.
  Future<String> coverPathFor(String bookId) async {
    final Directory coversDir = await _ensureSubdirectory(coversDirectoryName);
    return p.join(coversDir.path, '${_sanitizeBookId(bookId)}.png');
  }

  /// App-private directory storing offline cached Gemini TTS audio clips for [bookId]
  /// (`<appSupportDir>/gemini_audio/<bookId>/`), created if needed.
  Future<Directory> getGeminiAudioDir(String bookId) async {
    try {
      final Directory root = await _ensureSubdirectory(
        geminiAudioDirectoryName,
      );
      final Directory bookAudioDir = Directory(
        p.join(root.path, _sanitizeBookId(bookId)),
      );
      if (!await bookAudioDir.exists()) {
        await bookAudioDir.create(recursive: true);
      }
      return bookAudioDir;
    } catch (e, st) {
      if (e is AppException) rethrow;
      throw StorageException(
        'Failed to access Gemini audio cache directory for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Returns total size in bytes of all cached Gemini TTS audio files across all books.
  Future<int> getTotalGeminiAudioBytes() async {
    try {
      final Directory root = await getVaultRoot();
      final Directory audioRoot = Directory(
        p.join(root.path, geminiAudioDirectoryName),
      );
      if (!await audioRoot.exists()) return 0;

      int totalBytes = 0;
      await for (final FileSystemEntity entity in audioRoot.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          totalBytes += await entity.length();
        }
      }
      return totalBytes;
    } catch (e, st) {
      if (e is AppException) rethrow;
      throw StorageException(
        'Failed to calculate Gemini audio cache size.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Deletes all cached Gemini TTS audio clips under `<appSupportDir>/gemini_audio/`
  /// and returns the total number of bytes freed.
  Future<int> clearAllGeminiAudio() async {
    try {
      final Directory root = await getVaultRoot();
      final String canonicalRoot = p.normalize(root.absolute.path);
      final Directory audioRoot = Directory(
        p.join(canonicalRoot, geminiAudioDirectoryName),
      );
      if (!await audioRoot.exists()) return 0;

      final int freedBytes = await getTotalGeminiAudioBytes();
      if (_isPathInsideDirectory(audioRoot.path, canonicalRoot)) {
        await audioRoot.delete(recursive: true);
      }
      return freedBytes;
    } catch (e, st) {
      if (e is AppException) rethrow;
      throw StorageException(
        'Failed to clear Gemini audio cache.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Copies a local PDF file into `ApplicationSupportDirectory/books/<bookId>.pdf`.
  Future<VaultedPdfFile> importPdfFromFile({
    required String bookId,
    required String sourceFilePath,
  }) async {
    final File sourceFile = File(sourceFilePath);
    if (!await sourceFile.exists()) {
      throw PdfImportException(
        'Source PDF file not found: $sourceFilePath',
        reason: PdfImportErrorReason.fileNotFound,
      );
    }

    final int length = await sourceFile.length();
    if (length > AppLimits.pdfHardLimitBytes) {
      throw PdfImportException(
        'PDF file size ($length bytes) exceeds ${AppLimits.pdfHardLimitMb} MB limit.',
        reason: PdfImportErrorReason.fileTooLarge,
      );
    }

    return importPdfFromStream(
      bookId: bookId,
      byteStream: sourceFile.openRead(),
    );
  }

  /// Streams PDF bytes (ideal for Android SAF `content://` URIs via
  /// `PlatformFile.readAsByteStream()`) into `books/<bookId>.pdf` while
  /// enforcing [AppLimits.pdfHardLimitBytes] without loading the whole file in RAM.
  Future<VaultedPdfFile> importPdfFromStream({
    required String bookId,
    required Stream<List<int>> byteStream,
  }) async {
    final String destinationPath = await pdfPathFor(bookId);
    final File tempFile = File('$destinationPath.tmp');
    IOSink? sink;
    int totalBytes = 0;

    try {
      final IOSink activeSink = tempFile.openWrite();
      sink = activeSink;
      await for (final List<int> chunk in byteStream) {
        totalBytes += chunk.length;
        if (totalBytes > AppLimits.pdfHardLimitBytes) {
          sink = null;
          await activeSink.close();
          await _safeDeleteFile(tempFile);
          throw PdfImportException(
            'PDF stream exceeded ${AppLimits.pdfHardLimitMb} MB limit.',
            reason: PdfImportErrorReason.fileTooLarge,
          );
        }
        activeSink.add(chunk);
      }
      await activeSink.flush();
      sink = null;
      await activeSink.close();

      if (totalBytes == 0) {
        await _safeDeleteFile(tempFile);
        throw const PdfImportException(
          'Selected PDF file is empty.',
          reason: PdfImportErrorReason.corrupted,
        );
      }

      final File destFile = File(destinationPath);
      if (await destFile.exists()) {
        await destFile.delete();
      }
      await tempFile.rename(destinationPath);
      return VaultedPdfFile(localPath: destinationPath, fileSize: totalBytes);
    } on AppException {
      await _cleanupSinkAndTemp(sink, tempFile);
      rethrow;
    } catch (e, st) {
      await _cleanupSinkAndTemp(sink, tempFile);
      throw StorageException(
        'Failed to save imported PDF to local vault.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Writes in-memory PDF bytes into `books/<bookId>.pdf`.
  Future<VaultedPdfFile> importPdfFromBytes({
    required String bookId,
    required Uint8List bytes,
  }) async {
    if (bytes.isEmpty) {
      throw const PdfImportException(
        'Selected PDF file is empty.',
        reason: PdfImportErrorReason.corrupted,
      );
    }
    if (bytes.length > AppLimits.pdfHardLimitBytes) {
      throw PdfImportException(
        'PDF file size (${bytes.length} bytes) exceeds ${AppLimits.pdfHardLimitMb} MB limit.',
        reason: PdfImportErrorReason.fileTooLarge,
      );
    }
    return importPdfFromStream(
      bookId: bookId,
      byteStream: Stream<List<int>>.value(bytes),
    );
  }

  /// Saves rendered PNG thumbnail bytes into `covers/<bookId>.png`.
  Future<String> saveCoverPng({
    required String bookId,
    required Uint8List pngBytes,
  }) async {
    try {
      final String destinationPath = await coverPathFor(bookId);
      final File file = File(destinationPath);
      await file.writeAsBytes(pngBytes, flush: true);
      return destinationPath;
    } catch (e, st) {
      throw StorageException(
        'Failed to save cover thumbnail for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Safely deletes ONLY app-private files belonging to [bookId] inside the
  /// vault (`books/`, `covers/`, and `gemini_audio/<bookId>/`). External user
  /// source files are ignored.
  Future<void> deleteBookFiles({
    required String bookId,
    String? localPath,
    String? coverPath,
  }) async {
    try {
      final Directory root = await getVaultRoot();
      final String canonicalRoot = p.normalize(root.absolute.path);
      final String safeId = _sanitizeBookId(bookId);
      final Set<String> candidatePaths = <String>{
        p.join(canonicalRoot, booksDirectoryName, '$safeId.pdf'),
        p.join(canonicalRoot, coversDirectoryName, '$safeId.png'),
        if (localPath != null && localPath.trim().isNotEmpty) localPath,
        if (coverPath != null && coverPath.trim().isNotEmpty) coverPath,
      };

      for (final String candidate in candidatePaths) {
        if (_isPathInsideDirectory(candidate, canonicalRoot)) {
          await _safeDeleteFile(File(candidate));
        }
      }

      final Directory bookAudioDir = Directory(
        p.join(canonicalRoot, geminiAudioDirectoryName, safeId),
      );
      if (_isPathInsideDirectory(bookAudioDir.path, canonicalRoot) &&
          await bookAudioDir.exists()) {
        await bookAudioDir.delete(recursive: true);
      }
    } catch (e, st) {
      throw StorageException(
        'Failed to clean up local vault files for book $bookId.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Returns whether [filePath] resides inside NARRA's app-private vault.
  Future<bool> isInsideVault(String filePath) async {
    final Directory root = await getVaultRoot();
    return _isPathInsideDirectory(filePath, p.normalize(root.absolute.path));
  }

  Future<bool> fileExists(String? filePath) async {
    if (filePath == null || filePath.trim().isEmpty) return false;
    return File(filePath).exists();
  }

  bool _isPathInsideDirectory(String targetPath, String rootDirPath) {
    final String normalizedTarget = p.normalize(File(targetPath).absolute.path);
    return p.isWithin(rootDirPath, normalizedTarget);
  }

  Future<void> _cleanupSinkAndTemp(IOSink? sink, File tempFile) async {
    try {
      await sink?.close();
    } catch (_) {}
    await _safeDeleteFile(tempFile);
  }

  Future<void> _safeDeleteFile(File file) async {
    if (await file.exists()) {
      await file.delete();
    }
  }
}
