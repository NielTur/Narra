import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:narra/core/errors/app_exception.dart';

/// Minimal key-value storage abstraction backing [SecureStorageService] so
/// production uses Android Keystore (`FlutterSecureStorage`) while unit tests
/// can run cleanly with [InMemorySecureKeyValueStore].
abstract interface class SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class _FlutterSecureKeyValueStore implements SecureKeyValueStore {
  const _FlutterSecureKeyValueStore(this._storage);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// In-memory [SecureKeyValueStore] intended for unit and widget tests.
class InMemorySecureKeyValueStore implements SecureKeyValueStore {
  InMemorySecureKeyValueStore([Map<String, String>? initialValues])
    : _values = Map<String, String>.from(initialValues ?? const <String, String>{});

  final Map<String, String> _values;

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}

/// Encrypted key-value store wrapper for sensitive credentials such as the
/// optional user-provided Gemini API key and its privacy PIN hash.
///
/// Per PRD Section 8.7 & 12.5, secrets must NEVER be written to SQLite,
/// logged, or embedded in source code.
class SecureStorageService {
  SecureStorageService({
    FlutterSecureStorage? storage,
    SecureKeyValueStore? store,
  }) : _store =
           store ??
           _FlutterSecureKeyValueStore(
             storage ??
                 const FlutterSecureStorage(
                   aOptions: AndroidOptions(resetOnError: true),
                 ),
           );

  /// Creates an in-memory [SecureStorageService] for unit/widget testing.
  SecureStorageService.inMemory({
    String? initialApiKey,
    Map<String, String>? initialValues,
  }) : _store = InMemorySecureKeyValueStore(<String, String>{
         ...?initialValues,
         if (initialApiKey != null && initialApiKey.trim().isNotEmpty)
           geminiApiKeyStorageKey: initialApiKey.trim(),
       });

  static const String geminiApiKeyStorageKey = 'narra_gemini_api_key';
  static const String apiKeyPinHashStorageKey = 'narra_api_key_pin_hash';
  static const int minPinLength = 4;
  static const String _pinHashSalt = 'narra.reader.apikey.pin.salt.v1';

  final SecureKeyValueStore _store;

  /// Formats a saved API key into a non-sensitive masked preview such as
  /// `AIza••••••••••wxyz` (or `••••••••` for shorter keys).
  static String maskApiKey(String apiKey) {
    final String trimmed = apiKey.trim();
    if (trimmed.length < 10) {
      return '••••••••';
    }
    final String prefix = trimmed.substring(0, 4);
    final String suffix = trimmed.substring(trimmed.length - 4);
    return '$prefix••••••••••$suffix';
  }

  Future<String?> getGeminiApiKey() async {
    try {
      final String? value = await _store.read(geminiApiKeyStorageKey);
      if (value == null || value.trim().isEmpty) return null;
      return value.trim();
    } catch (e, st) {
      throw StorageException(
        'Failed to read Gemini API key from secure storage.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Returns a masked preview (e.g. `AIza••••••••••wxyz`) if an API key is
  /// stored, or `null` when no key has been saved.
  Future<String?> readGeminiApiKeyMasked() async {
    final String? key = await getGeminiApiKey();
    if (key == null || key.isEmpty) return null;
    return maskApiKey(key);
  }

  Future<void> setGeminiApiKey(String apiKey) async {
    final String trimmed = apiKey.trim();
    if (trimmed.isEmpty) {
      await deleteGeminiApiKey();
      return;
    }
    try {
      await _store.write(geminiApiKeyStorageKey, trimmed);
    } catch (e, st) {
      throw StorageException(
        'Failed to save Gemini API key to secure storage.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<void> deleteGeminiApiKey() async {
    try {
      await _store.delete(geminiApiKeyStorageKey);
    } catch (e, st) {
      throw StorageException(
        'Failed to delete Gemini API key from secure storage.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  Future<bool> hasGeminiApiKey() async {
    final String? key = await getGeminiApiKey();
    return key != null && key.isNotEmpty;
  }

  /// Returns whether a privacy PIN has been configured to guard revealing the
  /// saved Gemini API key.
  Future<bool> hasApiKeyPin() async {
    try {
      final String? stored = await _store.read(apiKeyPinHashStorageKey);
      return stored != null && stored.trim().isNotEmpty;
    } catch (e, st) {
      throw StorageException(
        'Failed to check API key privacy PIN status.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Validates [pin] (must be at least [minPinLength] characters after
  /// trimming) and stores its deterministic salted hash in secure storage.
  Future<void> saveApiKeyPin(String pin) async {
    final String trimmed = pin.trim();
    if (trimmed.length < minPinLength) {
      throw ArgumentError.value(
        pin.length,
        'pin',
        'PIN must be at least $minPinLength characters long.',
      );
    }
    final String digest = _computeSaltedPinHash(trimmed);
    try {
      await _store.write(apiKeyPinHashStorageKey, digest);
    } catch (e, st) {
      throw StorageException(
        'Failed to save API key privacy PIN.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Verifies [pin] against the stored salted PIN hash using constant-time
  /// string comparison.
  Future<bool> verifyApiKeyPin(String pin) async {
    final String trimmed = pin.trim();
    if (trimmed.isEmpty) return false;
    try {
      final String? stored = await _store.read(apiKeyPinHashStorageKey);
      if (stored == null || stored.isEmpty) return false;
      final String candidate = _computeSaltedPinHash(trimmed);
      return _constantTimeEquals(stored, candidate);
    } catch (e, st) {
      throw StorageException(
        'Failed to verify API key privacy PIN.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Removes the saved privacy PIN hash from secure storage.
  Future<void> clearApiKeyPin() async {
    try {
      await _store.delete(apiKeyPinHashStorageKey);
    } catch (e, st) {
      throw StorageException(
        'Failed to clear API key privacy PIN.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Deterministic salted multi-lane 256-bit iterative hash (pure Dart, zero
  /// external dependencies) for local PIN verification inside Keystore.
  static String _computeSaltedPinHash(String trimmedPin) {
    final List<int> input = utf8.encode('$_pinHashSalt:$trimmedPin');
    final List<int> state = List<int>.filled(8, 0);
    const List<int> seeds = <int>[
      0x6A09E667,
      0xBB67AE85,
      0x3C6EF372,
      0xA54FF53A,
      0x510E527F,
      0x9B05688C,
      0x1F83D9AB,
      0x5BE0CD19,
    ];
    for (int i = 0; i < 8; i++) {
      state[i] = seeds[i];
    }

    for (int round = 0; round < 64; round++) {
      for (int i = 0; i < input.length; i++) {
        final int lane = (i + round) & 7;
        final int prev = state[(lane + 7) & 7];
        final int next = state[(lane + 1) & 7];
        int v = (state[lane] ^ ((input[i] + round * 31 + i * 17) & 0xFFFFFFFF));
        v = ((v * 0x01000193) + prev + (next >>> 3)) & 0xFFFFFFFF;
        v = ((v << 13) | (v >>> 19)) & 0xFFFFFFFF;
        state[lane] = v ^ (next * 0x9E3779B1 & 0xFFFFFFFF);
      }
      for (int lane = 0; lane < 8; lane++) {
        final int mixed = (state[lane] ^ state[(lane + 3) & 7]) & 0xFFFFFFFF;
        state[lane] =
            ((((mixed << 7) | (mixed >>> 25)) + state[(lane + 5) & 7]) ^
                (seeds[lane] + round)) &
            0xFFFFFFFF;
      }
    }

    final StringBuffer hex = StringBuffer('v1:');
    for (final int word in state) {
      hex.write(word.toRadixString(16).padLeft(8, '0'));
    }
    return hex.toString();
  }

  static bool _constantTimeEquals(String a, String b) {
    final List<int> aUnits = a.codeUnits;
    final List<int> bUnits = b.codeUnits;
    int diff = aUnits.length ^ bUnits.length;
    final int maxLen = aUnits.length > bUnits.length
        ? aUnits.length
        : bUnits.length;
    for (int i = 0; i < maxLen; i++) {
      final int av = i < aUnits.length ? aUnits[i] : 0;
      final int bv = i < bUnits.length ? bUnits[i] : 0;
      diff |= av ^ bv;
    }
    return diff == 0;
  }
}
