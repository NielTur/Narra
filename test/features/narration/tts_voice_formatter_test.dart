import 'package:flutter_test/flutter_test.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/data/tts_voice_formatter.dart';

void main() {
  group('TtsVoiceFormatter', () {
    test('formats raw Android TTS identifiers into clear Indonesian labels', () {
      final FormattedTtsVoice idc = TtsVoiceFormatter.format(
        const TtsVoiceInfo(name: 'id-id-x-idc-local', locale: 'id-ID'),
      );
      expect(idc.title, 'Bahasa Indonesia (Narator C) · Lokal');
      expect(idc.subtitle, 'Offline · id-ID');
      expect(idc.isOnline, isFalse);
      expect(idc.isRecommended, isTrue);

      final FormattedTtsVoice idd = TtsVoiceFormatter.format(
        const TtsVoiceInfo(name: 'id-id-x-idd-network', locale: 'id-ID'),
      );
      expect(idd.title, 'Bahasa Indonesia (Narator D) · Online');
      expect(idd.subtitle, 'Online HD · id-ID');
      expect(idd.isOnline, isTrue);
      expect(idd.isRecommended, isTrue);

      final FormattedTtsVoice enUs = TtsVoiceFormatter.format(
        const TtsVoiceInfo(name: 'en-us-x-sfg-local', locale: 'en-US'),
      );
      expect(enUs.title, 'Bahasa Inggris AS (Narator SFG) · Lokal');
      expect(enUs.subtitle, 'Offline · en-US');

      final FormattedTtsVoice enGb = TtsVoiceFormatter.format(
        const TtsVoiceInfo(name: 'en-gb-x-gba-network', locale: 'en-GB'),
      );
      expect(enGb.title, 'Bahasa Inggris UK (Narator GBA) · Online');
      expect(enGb.subtitle, 'Online HD · en-GB');

      final FormattedTtsVoice arNeural = TtsVoiceFormatter.format(
        const TtsVoiceInfo(name: 'ar-xa-x-arc-local', locale: 'ar-XA'),
      );
      expect(arNeural.title, 'Bahasa Arab (Narator ARC) · Lokal');
      expect(arNeural.subtitle, 'Offline · ar-XA');

      final FormattedTtsVoice arDefault = TtsVoiceFormatter.format(
        const TtsVoiceInfo(name: 'ar-language', locale: 'ar'),
      );
      expect(arDefault.title, 'Bahasa Arab (Bawaan) · Lokal');
      expect(arDefault.subtitle, 'Offline · ar');
      expect(arDefault.isRecommended, isFalse);
    });

    test('sorts Bahasa Indonesia first, then Bahasa Inggris, then others alphabetically', () {
      const List<TtsVoiceInfo> rawVoices = <TtsVoiceInfo>[
        TtsVoiceInfo(name: 'ja-jp-x-jab-local', locale: 'ja-JP'),
        TtsVoiceInfo(name: 'ar-language', locale: 'ar'),
        TtsVoiceInfo(name: 'en-us-x-sfg-local', locale: 'en-US'),
        TtsVoiceInfo(name: 'id-id-default', locale: 'id-ID'),
        TtsVoiceInfo(name: 'id-id-x-idd-network', locale: 'id-ID'),
        TtsVoiceInfo(name: 'fr-fr-x-fra-local', locale: 'fr-FR'),
        TtsVoiceInfo(name: 'id-id-x-idc-local', locale: 'id-ID'),
      ];

      final List<FormattedTtsVoice> sorted = TtsVoiceFormatter.sortForPicker(
        rawVoices,
      );

      // First 3 must be Indonesian (recommended neural before default).
      expect(sorted[0].languageCode, 'id');
      expect(sorted[0].isRecommended, isTrue);
      expect(sorted[1].languageCode, 'id');
      expect(sorted[1].isRecommended, isTrue);
      expect(sorted[2].voice.name, 'id-id-default');

      // Next must be English.
      expect(sorted[3].languageCode, 'en');
      expect(sorted[3].voice.name, 'en-us-x-sfg-local');

      // Remaining sorted alphabetically by Indonesian language name:
      // Bahasa Arab -> Bahasa Jepang -> Bahasa Prancis.
      expect(sorted[4].languageName, 'Bahasa Arab');
      expect(sorted[5].languageName, 'Bahasa Jepang');
      expect(sorted[6].languageName, 'Bahasa Prancis');
    });

    test('matches search queries against both friendly labels and raw codes', () {
      final FormattedTtsVoice idVoice = TtsVoiceFormatter.format(
        const TtsVoiceInfo(name: 'id-id-x-idc-local', locale: 'id-ID'),
      );
      final FormattedTtsVoice enVoice = TtsVoiceFormatter.format(
        const TtsVoiceInfo(name: 'en-gb-x-gba-network', locale: 'en-GB'),
      );

      expect(idVoice.matchesQuery('indonesia'), isTrue);
      expect(idVoice.matchesQuery('lokal'), isTrue);
      expect(idVoice.matchesQuery('narator c'), isTrue);
      expect(idVoice.matchesQuery('id-id'), isTrue);
      expect(idVoice.matchesQuery('inggris'), isFalse);

      expect(enVoice.matchesQuery('inggris'), isTrue);
      expect(enVoice.matchesQuery('online'), isTrue);
      expect(enVoice.matchesQuery('en-gb'), isTrue);
      expect(enVoice.matchesQuery('gba'), isTrue);
    });
  });
}
