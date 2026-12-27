import 'package:flutter_test/flutter_test.dart';
import 'package:narra/core/services/secure_storage_service.dart';

void main() {
  late InMemorySecureKeyValueStore rawStore;
  late SecureStorageService service;

  setUp(() {
    rawStore = InMemorySecureKeyValueStore();
    service = SecureStorageService(store: rawStore);
  });

  group('Gemini API key storage and masked preview', () {
    test('returns null masked preview when no key is saved', () async {
      expect(await service.hasGeminiApiKey(), isFalse);
      expect(await service.getGeminiApiKey(), isNull);
      expect(await service.readGeminiApiKeyMasked(), isNull);
    });

    test('saves trimmed key and returns masked preview without exposing middle characters', () async {
      await service.setGeminiApiKey('  AIzaSyDemoExampleKey1234567890wxyz  ');

      expect(await service.hasGeminiApiKey(), isTrue);
      expect(
        await service.getGeminiApiKey(),
        'AIzaSyDemoExampleKey1234567890wxyz',
      );
      expect(
        await service.readGeminiApiKeyMasked(),
        'AIza••••••••••wxyz',
      );

      // Short keys mask completely.
      await service.setGeminiApiKey('short123');
      expect(await service.readGeminiApiKeyMasked(), '••••••••');

      await service.deleteGeminiApiKey();
      expect(await service.hasGeminiApiKey(), isFalse);
      expect(await service.readGeminiApiKeyMasked(), isNull);
    });
  });

  group('API key privacy PIN', () {
    test('rejects empty or shorter than 4-character PIN with ArgumentError', () async {
      expect(() => service.saveApiKeyPin(''), throwsArgumentError);
      expect(() => service.saveApiKeyPin('   '), throwsArgumentError);
      expect(() => service.saveApiKeyPin('123'), throwsArgumentError);
      expect(() => service.saveApiKeyPin(' 12 '), throwsArgumentError);
      expect(await service.hasApiKeyPin(), isFalse);
    });

    test('stores salted hash (never plaintext), verifies matching PIN, rejects wrong PIN, and clears cleanly', () async {
      await service.saveApiKeyPin(' 4829 ');

      expect(await service.hasApiKeyPin(), isTrue);

      final String? rawStoredHash = await rawStore.read(
        SecureStorageService.apiKeyPinHashStorageKey,
      );
      expect(rawStoredHash, isNotNull);
      expect(rawStoredHash, startsWith('v1:'));
      expect(rawStoredHash, isNot(contains('4829')));

      expect(await service.verifyApiKeyPin('4829'), isTrue);
      expect(await service.verifyApiKeyPin(' 4829 '), isTrue);
      expect(await service.verifyApiKeyPin('4828'), isFalse);
      expect(await service.verifyApiKeyPin('0000'), isFalse);
      expect(await service.verifyApiKeyPin(''), isFalse);

      await service.clearApiKeyPin();
      expect(await service.hasApiKeyPin(), isFalse);
      expect(await service.verifyApiKeyPin('4829'), isFalse);
    });
  });
}
