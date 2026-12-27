import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempRoot;
  late Directory vaultDir;
  late Directory externalDir;
  late FileVaultService vault;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('narra_vault_test_');
    vaultDir = Directory(p.join(tempRoot.path, 'app_support'));
    externalDir = Directory(p.join(tempRoot.path, 'user_downloads'));
    await vaultDir.create(recursive: true);
    await externalDir.create(recursive: true);
    vault = FileVaultService(supportDirectoryProvider: () async => vaultDir);
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('copies PDF and cover into vault and deletes only app-private files', () async {
    final File externalPdf = File(p.join(externalDir.path, 'original.pdf'));
    await externalPdf.writeAsBytes(Uint8List.fromList(<int>[37, 80, 68, 70, 45, 49, 46, 52]));

    final VaultedPdfFile stored = await vault.importPdfFromFile(
      bookId: 'book-42',
      sourceFilePath: externalPdf.path,
    );

    expect(await File(stored.localPath).exists(), isTrue);
    expect(stored.fileSize, 8);
    expect(await vault.isInsideVault(stored.localPath), isTrue);
    expect(await vault.isInsideVault(externalPdf.path), isFalse);

    final String coverPath = await vault.saveCoverPng(
      bookId: 'book-42',
      pngBytes: Uint8List.fromList(<int>[137, 80, 78, 71]),
    );
    expect(await File(coverPath).exists(), isTrue);

    // Attempt deletion passing the external file path too: must NEVER delete external source.
    await vault.deleteBookFiles(
      bookId: 'book-42',
      localPath: externalPdf.path,
      coverPath: coverPath,
    );

    expect(await File(stored.localPath).exists(), isFalse);
    expect(await File(coverPath).exists(), isFalse);
    expect(await externalPdf.exists(), isTrue);
  });

  test('manages per-book Gemini audio cache directory, byte totals, book deletion cleanup, and clearAllGeminiAudio', () async {
    expect(await vault.getTotalGeminiAudioBytes(), 0);
    expect(await vault.clearAllGeminiAudio(), 0);

    final Directory book1Dir = await vault.getGeminiAudioDir('book-1');
    final Directory book2Dir = await vault.getGeminiAudioDir('book-2');
    expect(await book1Dir.exists(), isTrue);
    expect(await book2Dir.exists(), isTrue);
    expect(await vault.isInsideVault(book1Dir.path), isTrue);

    final File clip1 = File(p.join(book1Dir.path, 'seg_0.wav'));
    final File clip2 = File(p.join(book2Dir.path, 'seg_0.wav'));
    await clip1.writeAsBytes(Uint8List(1200));
    await clip2.writeAsBytes(Uint8List(800));

    expect(await vault.getTotalGeminiAudioBytes(), 2000);

    // Deleting book-1 must remove its Gemini audio dir without touching book-2.
    await vault.deleteBookFiles(bookId: 'book-1');
    expect(await book1Dir.exists(), isFalse);
    expect(await book2Dir.exists(), isTrue);
    expect(await vault.getTotalGeminiAudioBytes(), 800);

    // Clearing all Gemini audio removes remaining book caches and returns bytes freed.
    final int freed = await vault.clearAllGeminiAudio();
    expect(freed, 800);
    expect(await book2Dir.exists(), isFalse);
    expect(await vault.getTotalGeminiAudioBytes(), 0);
  });
}
