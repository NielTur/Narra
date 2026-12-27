import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/services/file_vault_service.dart';
import 'package:narra/core/services/secure_storage_service.dart';
import 'package:narra/database/app_database.dart';
import 'package:narra/database/daos/settings_dao.dart';
import 'package:narra/database/database_providers.dart';
import 'package:narra/database/db_schema.dart';
import 'package:narra/features/narration/data/gemini_tts_service.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/data/tts_providers.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:narra/features/settings/presentation/settings_controller.dart';
import 'package:narra/features/settings/presentation/settings_screen.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _StubTtsAdapter implements TtsAdapter {
  _StubTtsAdapter({this.voices = const <TtsVoiceInfo>[]});

  final List<TtsVoiceInfo> voices;

  @override
  Future<List<TtsVoiceInfo>> getAvailableVoices() async => voices;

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

  group('SettingsController AI, PIN Reveal, Connection Test & Secure Storage', () {
    test(
      'enforces consent, persists all Wave 2-3 toggles, manages PIN-gated key reveal, tests Gemini connection, and keeps API key out of SQLite',
      () async {
        final AppDatabase db = AppDatabase(
          databaseFactory: databaseFactoryFfi,
          inMemory: true,
        );
        await db.database;
        addTearDown(db.close);

        final Directory tempDir = await Directory.systemTemp.createTemp(
          'narra_ai_settings_test_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            try {
              await tempDir.delete(recursive: true);
            } catch (_) {}
          }
        });

        final SecureStorageService fakeStorage =
            SecureStorageService.inMemory();
        final FileVaultService fakeVault = FileVaultService(
          supportDirectoryProvider: () async => tempDir,
        );
        final GeminiTtsService ttsService = GeminiTtsService(
          secureStorage: fakeStorage,
          fileVaultService: fakeVault,
          tempDirectoryProvider: () async => tempDir,
        );
        addTearDown(ttsService.dispose);

        int nextStatus = 200;
        String? nextErrorDetail;
        bool simulateOffline = false;
        int connectionCalls = 0;
        final List<http.Request> capturedRequests = <http.Request>[];
        final MockClient mockHttp = MockClient((http.Request req) async {
          connectionCalls++;
          capturedRequests.add(req);
          if (simulateOffline) {
            throw const SocketException('offline');
          }
          expect(req.url.queryParameters, isEmpty);
          expect(req.headers['x-goog-api-key'], isNotEmpty);
          if (req.url.path.endsWith(':generateContent')) {
            expect(req.method, 'POST');
            final Map<String, Object?> body =
                jsonDecode(req.body) as Map<String, Object?>;
            final Map<String, Object?> genConfig =
                body['generationConfig']! as Map<String, Object?>;
            expect(genConfig['thinkingConfig'], <String, Object?>{
              'thinkingLevel': 'MINIMAL',
            });
          } else {
            expect(req.method, 'GET');
          }
          if (nextStatus >= 400 && nextErrorDetail != null) {
            return http.Response(
              jsonEncode(<String, Object?>{
                'error': <String, Object?>{
                  'code': nextStatus,
                  'message': nextErrorDetail,
                },
              }),
              nextStatus,
            );
          }
          return http.Response(
            '{"candidates":[{"content":{"parts":[{"text":"OK"}]}}]}',
            nextStatus,
          );
        });

        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(db),
            fileVaultServiceProvider.overrideWithValue(fakeVault),
            secureStorageServiceProvider.overrideWithValue(fakeStorage),
            ttsAdapterProvider.overrideWithValue(_StubTtsAdapter()),
            geminiTtsServiceProvider.overrideWithValue(ttsService),
            geminiConnectionHttpClientProvider.overrideWithValue(mockHttp),
          ],
        );
        addTearDown(container.dispose);

        final UserSettings initial = await container.read(
          settingsControllerProvider.future,
        );
        expect(initial.aiAnalysisEnabled, isFalse);
        expect(initial.aiConsentAccepted, isFalse);
        expect(initial.useGeminiTts, isFalse);
        expect(initial.geminiVoiceName, AppLimits.defaultGeminiVoiceName);
        expect(initial.readFootnotesAloud, isTrue);
        expect(initial.naturalOfflineProsody, isTrue);
        expect(await container.read(hasGeminiApiKeyProvider.future), isFalse);
        expect(await container.read(maskedGeminiApiKeyProvider.future), isNull);
        expect(await container.read(hasApiKeyPinProvider.future), isFalse);

        final SettingsController controller = container.read(
          settingsControllerProvider.notifier,
        );

        // Connection test without key makes ZERO HTTP calls.
        final GeminiConnectionResult missingResult =
            await controller.testGeminiConnection();
        expect(missingResult.status, GeminiConnectionStatus.missingKey);
        expect(connectionCalls, 0);

        // Persisting readFootnotesAloud & naturalOfflineProsody to SQLite v4.
        await controller.updateReadFootnotesAloud(false);
        expect(
          (await SettingsDao(db).getSettings()).readFootnotesAloud,
          isFalse,
        );
        await controller.updateReadFootnotesAloud(true);

        await controller.updateNaturalOfflineProsody(false);
        expect(
          (await SettingsDao(db).getSettings()).naturalOfflineProsody,
          isFalse,
        );
        await controller.updateNaturalOfflineProsody(true);

        // Consent enforcement before enabling AI or Gemini TTS.
        await controller.updateAiAnalysis(true);
        await controller.updateUseGeminiTts(true);
        expect(
          container.read(settingsControllerProvider).requireValue.aiAnalysisEnabled,
          isFalse,
        );
        expect(
          container.read(settingsControllerProvider).requireValue.useGeminiTts,
          isFalse,
        );

        final int revBeforeConsent = container.read(
          analysisCacheRevisionProvider,
        );
        await controller.acceptAiConsent(enableAi: true);
        expect(
          container.read(analysisCacheRevisionProvider),
          greaterThan(revBeforeConsent),
        );
        await controller.updateUseGeminiTts(true);
        await controller.updateGeminiVoiceName('Charon');
        final UserSettings persistedSettings =
            await SettingsDao(db).getSettings();
        expect(persistedSettings.aiConsentAccepted, isTrue);
        expect(persistedSettings.aiAnalysisEnabled, isTrue);
        expect(persistedSettings.useGeminiTts, isTrue);
        expect(persistedSettings.geminiVoiceName, 'Charon');

        // Saving API key writes ONLY to secure storage (never SQLite), bumps
        // analysisCacheRevisionProvider, & provides masked preview.
        const String testSecret = 'AIzaSySecretKey1234567890wxyz';
        final int revBeforeKey = container.read(analysisCacheRevisionProvider);
        await controller.saveGeminiApiKey(testSecret);
        expect(
          container.read(analysisCacheRevisionProvider),
          greaterThan(revBeforeKey),
        );
        expect(await fakeStorage.getGeminiApiKey(), testSecret);
        expect(await container.read(hasGeminiApiKeyProvider.future), isTrue);
        expect(
          await container.read(maskedGeminiApiKeyProvider.future),
          SecureStorageService.maskApiKey(testSecret),
        );

        final rawRows = await (await db.database).query(
          DbSchema.tableUserSettings,
        );
        expect(rawRows.toString(), isNot(contains(testSecret)));

        // PIN-gated reveal: set PIN, reject wrong PIN, reveal on right PIN.
        await controller.setApiKeyPin('4321');
        expect(await container.read(hasApiKeyPinProvider.future), isTrue);
        expect(await controller.verifyAndRevealApiKey('0000'), isNull);
        expect(await controller.verifyAndRevealApiKey('4321'), testSecret);

        // Connection tests: 200 OK (POST generateContent + GET TTS model), 401 invalid, 429 quota, offline SocketException.
        nextStatus = 200;
        final GeminiConnectionResult okRes =
            await controller.testGeminiConnection();
        expect(okRes.status, GeminiConnectionStatus.ok);
        expect(okRes.message, isNot(contains(testSecret)));
        expect(
          capturedRequests.any(
            (r) =>
                r.method == 'POST' &&
                r.url.path.contains('gemini-3.5-flash-lite:generateContent'),
          ),
          isTrue,
        );
        expect(
          capturedRequests.any(
            (r) =>
                r.method == 'GET' &&
                r.url.path.contains('gemini-3.8-flash-lite-tts'),
          ),
          isTrue,
        );

        nextStatus = 401;
        nextErrorDetail = 'API key not valid for $testSecret';
        final GeminiConnectionResult invalidRes =
            await controller.testGeminiConnection();
        expect(invalidRes.status, GeminiConnectionStatus.invalidKey);
        expect(invalidRes.message, contains('API key not valid'));
        expect(invalidRes.message, isNot(contains(testSecret)));

        nextStatus = 429;
        nextErrorDetail = null;
        final GeminiConnectionResult quotaRes =
            await controller.testGeminiConnection();
        expect(quotaRes.status, GeminiConnectionStatus.quotaExceeded);

        simulateOffline = true;
        final GeminiConnectionResult offlineRes =
            await controller.testGeminiConnection();
        expect(offlineRes.status, GeminiConnectionStatus.networkError);
        expect(connectionCalls, 5);

        // Clearing analysis cache clears both vault Gemini audio and temp WAVs.
        final Directory bookAudioDir = await fakeVault.getGeminiAudioDir(
          'book-cache-1',
        );
        final File vaultWav = File(p.join(bookAudioDir.path, 'batch.wav'));
        await vaultWav.writeAsBytes(List<int>.filled(2048, 2));
        container.invalidate(geminiAudioCacheBytesProvider);
        expect(
          await container.read(geminiAudioCacheBytesProvider.future),
          2048,
        );
        final int cleared = await controller.clearAnalysisCache();
        expect(cleared, greaterThanOrEqualTo(1));
        expect(await vaultWav.exists(), isFalse);
        expect(await container.read(geminiAudioCacheBytesProvider.future), 0);

        // Forgot PIN safe reset clears both key and PIN.
        await controller.resetApiKeyAndPin();
        expect(await container.read(hasGeminiApiKeyProvider.future), isFalse);
        expect(await container.read(hasApiKeyPinProvider.future), isFalse);
      },
    );
  });

  group('SettingsScreen PIN-gated API key, Connection Test & Friendly Voices', () {
    testWidgets(
      'shows masked saved key preview, enforces PIN creation/verification to reveal, runs Uji Koneksi Gemini, and displays friendly voices cleanly at 360x640',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final AppDatabase db = AppDatabase(
          databaseFactory: databaseFactoryFfi,
          inMemory: true,
        );
        await tester.runAsync(() => db.database);
        addTearDown(() async => tester.runAsync(db.close));

        final SecureStorageService fakeStorage =
            SecureStorageService.inMemory();
        final Directory vaultDir = Directory.systemTemp.createTempSync(
          'narra_settings_360_vault_',
        );
        addTearDown(() {
          if (vaultDir.existsSync()) {
            try {
              vaultDir.deleteSync(recursive: true);
            } catch (_) {}
          }
        });
        final FileVaultService fakeVault = FileVaultService(
          supportDirectoryProvider: () async => vaultDir,
        );

        final MockClient mockHttp = MockClient(
          (_) async => http.Response('{"name":"models/gemini-2.5-flash"}', 200),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              appDatabaseProvider.overrideWithValue(db),
              fileVaultServiceProvider.overrideWithValue(fakeVault),
              secureStorageServiceProvider.overrideWithValue(fakeStorage),
              geminiConnectionHttpClientProvider.overrideWithValue(mockHttp),
              ttsAdapterProvider.overrideWithValue(
                _StubTtsAdapter(
                  voices: const <TtsVoiceInfo>[
                    TtsVoiceInfo(name: 'ar-language', locale: 'ar'),
                    TtsVoiceInfo(name: 'en-us-x-sfg-local', locale: 'en-US'),
                    TtsVoiceInfo(name: 'id-id-x-idc-local', locale: 'id-ID'),
                  ],
                ),
              ),
            ],
            child: const MaterialApp(home: SettingsScreen()),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final Finder scrollable = find.byType(Scrollable).first;

        // 1. Footnote & Prosody toggles work cleanly at 360x640.
        await tester.scrollUntilVisible(
          find.byKey(const Key('read_footnotes_aloud_switch')),
          150,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('Bacakan Catatan Kaki (Footnote)'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.byKey(const Key('natural_offline_prosody_switch')),
          150,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('Prosody Alami (Android TTS)'), findsOneWidget);

        // 2. Device voice picker shows human-friendly Indonesian labels (ID -> EN -> AR) + 'Rekomendasi'.
        await tester.scrollUntilVisible(
          find.text('Suara TTS Perangkat'),
          150,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Suara TTS Perangkat'));
        await tester.pumpAndSettle();
        expect(
          find.text('Default Otomatis (Sesuai Bahasa Buku)'),
          findsOneWidget,
        );
        expect(
          find.text('Bahasa Indonesia (Narator C) · Lokal'),
          findsOneWidget,
        );
        expect(
          find.text('Bahasa Inggris AS (Narator SFG) · Lokal'),
          findsOneWidget,
        );
        expect(find.text('Rekomendasi'), findsWidgets);
        await tester.scrollUntilVisible(
          find.text('Bahasa Arab (Bawaan) · Lokal'),
          120,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        expect(find.text('Bahasa Arab (Bawaan) · Lokal'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.scrollUntilVisible(
          find.text('Bahasa Indonesia (Narator C) · Lokal'),
          -120,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bahasa Indonesia (Narator C) · Lokal'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        // Friendly title appears on main Settings row too!
        expect(
          find.text('Bahasa Indonesia (Narator C) · Lokal'),
          findsOneWidget,
        );

        // 3. Gemini TTS consent + voice picker at 360x640.
        await tester.scrollUntilVisible(
          find.byKey(const Key('gemini_tts_switch')),
          200,
          scrollable: scrollable,
        );
        await tester.ensureVisible(find.byKey(const Key('gemini_tts_switch')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('gemini_tts_switch')));
        await tester.pumpAndSettle();
        expect(find.text('Persetujuan Analisis AI (Gemini)'), findsOneWidget);
        await tester.tap(find.text('Setuju & Aktifkan'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        // 4. Save API key -> displays dedicated Saved Key Box with masked preview.
        const String rawKey = 'AIzaSyDemoKey0123456789wxyz';
        await tester.scrollUntilVisible(
          find.byKey(const Key('ai_api_key_save_button')),
          200,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('ai_api_key_field')),
          rawKey,
        );
        await tester.tap(find.byKey(const Key('ai_api_key_save_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('saved_api_key_box')), findsOneWidget);
        expect(
          find.text(SecureStorageService.maskApiKey(rawKey)),
          findsOneWidget,
        );
        expect(find.text(rawKey), findsNothing);
        expect(tester.takeException(), isNull);

        // 5. Tap eye toggle with no PIN -> Create PIN dialog -> saves PIN & reveals key!
        await tester.ensureVisible(
          find.byKey(const Key('saved_api_key_eye_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('saved_api_key_eye_button')));
        await tester.pumpAndSettle();
        expect(find.text('Buat Kata Sandi / PIN Privasi'), findsOneWidget);

        await tester.enterText(find.byKey(const Key('create_pin_field')), '4321');
        await tester.enterText(
          find.byKey(const Key('confirm_pin_field')),
          '4321',
        );
        await tester.tap(find.byKey(const Key('create_pin_submit_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.text(rawKey), findsOneWidget);

        // Hide key again, then test wrong PIN & right PIN verification.
        await tester.tap(find.byKey(const Key('saved_api_key_eye_button')));
        await tester.pumpAndSettle();
        expect(find.text(rawKey), findsNothing);

        await tester.tap(find.byKey(const Key('saved_api_key_eye_button')));
        await tester.pumpAndSettle();
        expect(find.text('Masukkan Kata Sandi / PIN'), findsOneWidget);

        await tester.enterText(find.byKey(const Key('verify_pin_field')), '0000');
        await tester.tap(find.byKey(const Key('verify_pin_submit_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('PIN atau kata sandi salah'), findsOneWidget);

        await tester.enterText(find.byKey(const Key('verify_pin_field')), '4321');
        await tester.tap(find.byKey(const Key('verify_pin_submit_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.text(rawKey), findsOneWidget);

        // Hide so 30s auto-hide timer is canceled cleanly before teardown.
        await tester.tap(find.byKey(const Key('saved_api_key_eye_button')));
        await tester.pumpAndSettle();

        // 6. Tap 'Uji Koneksi Gemini' -> displays inline success banner.
        await tester.ensureVisible(
          find.byKey(const Key('ai_test_connection_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('ai_test_connection_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('ai_connection_result')), findsOneWidget);
        expect(find.textContaining('Koneksi Gemini berhasil'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 7. Scroll to AI Studio guide & offline audio cache size -> zero overflow.
        await tester.scrollUntilVisible(
          find.byKey(const Key('gemini_audio_cache_size')),
          200,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Audio Gemini offline tersimpan:'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
