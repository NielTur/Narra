import 'package:flutter/foundation.dart';
import 'package:narra/core/utils/language_detector.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';

/// Human-friendly representation of an installed Android TTS voice for the
/// Settings screen and voice picker.
@immutable
class FormattedTtsVoice {
  const FormattedTtsVoice({
    required this.voice,
    required this.title,
    required this.subtitle,
    required this.languageCode,
    required this.languageName,
    required this.isOnline,
    required this.isRecommended,
  });

  final TtsVoiceInfo voice;
  final String title;
  final String subtitle;
  final String languageCode;
  final String languageName;
  final bool isOnline;
  final bool isRecommended;

  /// Matches both user-friendly Indonesian labels (`indonesia`, `inggris`,
  /// `lokal`, `online`, `narator`) and raw voice identifiers/locales.
  bool matchesQuery(String query) {
    final String normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return true;
    return title.toLowerCase().contains(normalized) ||
        subtitle.toLowerCase().contains(normalized) ||
        languageName.toLowerCase().contains(normalized) ||
        voice.name.toLowerCase().contains(normalized) ||
        voice.locale.toLowerCase().contains(normalized);
  }
}

/// Transforms raw Android TTS voice identifiers (e.g. `id-id-x-idc-local`,
/// `en-us-x-sfg-local`, `ar-language`) into clear Indonesian labels and sorts
/// voices logically: Bahasa Indonesia -> Bahasa Inggris -> other languages.
abstract final class TtsVoiceFormatter {
  static final RegExp _googleVariantRegex = RegExp(
    r'^([a-z]{2,3})(?:[-_]([a-z0-9]{2,4}))?-x-([a-z0-9]+)-(local|network)$',
    caseSensitive: false,
  );
  static final RegExp _languageOnlyRegex = RegExp(
    r'^([a-z]{2,3})(?:[-_]([a-z0-9]{2,4}))?-language$',
    caseSensitive: false,
  );
  static final RegExp _localePairRegex = RegExp(
    r'^([a-z]{2,3})(?:[-_]([a-z0-9]{2,4}))?',
    caseSensitive: false,
  );

  static const Map<String, String> _languageNames = <String, String>{
    'id': 'Bahasa Indonesia',
    'in': 'Bahasa Indonesia',
    'en': 'Bahasa Inggris',
    'ar': 'Bahasa Arab',
    'jv': 'Bahasa Jawa',
    'su': 'Bahasa Sunda',
    'ms': 'Bahasa Melayu',
    'ja': 'Bahasa Jepang',
    'ko': 'Bahasa Korea',
    'zh': 'Bahasa Mandarin',
    'fr': 'Bahasa Prancis',
    'de': 'Bahasa Jerman',
    'es': 'Bahasa Spanyol',
    'ru': 'Bahasa Rusia',
    'hi': 'Bahasa Hindi',
    'pt': 'Bahasa Portugis',
    'it': 'Bahasa Italia',
    'nl': 'Bahasa Belanda',
    'th': 'Bahasa Thailand',
    'vi': 'Bahasa Vietnam',
    'tr': 'Bahasa Turki',
    'pl': 'Bahasa Polandia',
    'sv': 'Bahasa Swedia',
    'fil': 'Bahasa Filipino',
    'tl': 'Bahasa Tagalog',
  };

  /// Formats a raw [TtsVoiceInfo] into a human-friendly Indonesian label.
  static FormattedTtsVoice format(TtsVoiceInfo voice) {
    final String rawName = voice.name.trim();
    final String lowerName = rawName.toLowerCase();
    final String rawLocale = voice.locale.trim().replaceAll('_', '-');

    String langCode = '';
    String regionCode = '';
    String? variantLabel;
    bool isOnline = lowerName.contains('network') || lowerName.contains('cloud');

    final RegExpMatch? googleMatch = _googleVariantRegex.firstMatch(rawName);
    if (googleMatch != null) {
      langCode = _normalizeLangCode(googleMatch.group(1)!);
      regionCode = (googleMatch.group(2) ?? '').toUpperCase();
      final String code = googleMatch.group(3)!.toLowerCase();
      final String transport = googleMatch.group(4)!.toLowerCase();
      isOnline = transport == 'network';
      variantLabel = _formatVariantLabel(langCode: langCode, code: code);
    } else {
      final RegExpMatch? langOnlyMatch = _languageOnlyRegex.firstMatch(rawName);
      if (langOnlyMatch != null) {
        langCode = _normalizeLangCode(langOnlyMatch.group(1)!);
        regionCode = (langOnlyMatch.group(2) ?? '').toUpperCase();
        variantLabel = 'Bawaan';
        isOnline = false;
      } else {
        final String source = rawLocale.isNotEmpty ? rawLocale : rawName;
        final RegExpMatch? pair = _localePairRegex.firstMatch(source);
        if (pair != null) {
          langCode = _normalizeLangCode(pair.group(1)!);
          regionCode = (pair.group(2) ?? '').toUpperCase();
        }
        variantLabel = _extractFallbackVariant(rawName);
      }
    }

    // Backfill region from locale if voice name omitted it.
    if (regionCode.isEmpty && rawLocale.isNotEmpty) {
      final RegExpMatch? locPair = _localePairRegex.firstMatch(rawLocale);
      if (locPair != null) {
        if (langCode.isEmpty) {
          langCode = _normalizeLangCode(locPair.group(1)!);
        }
        regionCode = (locPair.group(2) ?? '').toUpperCase();
      }
    }

    final String languageName = _resolveLanguageName(langCode, regionCode);
    final String transportTag = isOnline ? 'Online' : 'Lokal';
    final String title = '$languageName ($variantLabel) · $transportTag';

    final String displayLocale = _resolveDisplayLocale(
      rawLocale: rawLocale,
      langCode: langCode,
      regionCode: regionCode,
    );
    final String modePrefix = isOnline ? 'Online HD' : 'Offline';
    final String subtitle = displayLocale.isNotEmpty
        ? '$modePrefix · $displayLocale'
        : modePrefix;

    return FormattedTtsVoice(
      voice: voice,
      title: title,
      subtitle: subtitle,
      languageCode: langCode,
      languageName: languageName,
      isOnline: isOnline,
      isRecommended: TtsVoiceRanker.isRecommendedVoice(voice),
    );
  }

  /// Convenience helper for displaying a saved voice name cleanly in Settings.
  static String formatVoiceName(
    String voiceName, {
    List<TtsVoiceInfo> availableVoices = const <TtsVoiceInfo>[],
  }) {
    for (final TtsVoiceInfo v in availableVoices) {
      if (v.name == voiceName) {
        return format(v).title;
      }
    }
    return format(TtsVoiceInfo(name: voiceName, locale: '')).title;
  }

  /// Sorts voices for the picker: Bahasa Indonesia first (recommended neural
  /// first), then Bahasa Inggris, then all other languages alphabetically.
  static List<FormattedTtsVoice> sortForPicker(List<TtsVoiceInfo> voices) {
    final List<FormattedTtsVoice> formatted = voices
        .map(format)
        .toList(growable: false);
    final List<FormattedTtsVoice> copy = List<FormattedTtsVoice>.of(formatted);

    copy.sort((FormattedTtsVoice a, FormattedTtsVoice b) {
      final int bucketCmp = _languagePriority(
        a.languageCode,
      ).compareTo(_languagePriority(b.languageCode));
      if (bucketCmp != 0) return bucketCmp;

      if (_languagePriority(a.languageCode) == 2) {
        final int langNameCmp = a.languageName.compareTo(b.languageName);
        if (langNameCmp != 0) return langNameCmp;
      }

      final int recCmp = (b.isRecommended ? 1 : 0).compareTo(
        a.isRecommended ? 1 : 0,
      );
      if (recCmp != 0) return recCmp;

      final BookLanguage? preferred = switch (a.languageCode) {
        'id' => BookLanguage.indonesian,
        'en' => BookLanguage.english,
        _ => null,
      };
      final int scoreCmp = TtsVoiceRanker.scoreVoice(
        b.voice,
        preferredLanguage: preferred,
      ).compareTo(
        TtsVoiceRanker.scoreVoice(a.voice, preferredLanguage: preferred),
      );
      if (scoreCmp != 0) return scoreCmp;

      return a.title.compareTo(b.title);
    });

    return copy;
  }

  static int _languagePriority(String langCode) {
    if (langCode == 'id') return 0;
    if (langCode == 'en') return 1;
    return 2;
  }

  static String _normalizeLangCode(String code) {
    final String lower = code.trim().toLowerCase();
    if (lower == 'in') return 'id';
    return lower;
  }

  static String _resolveLanguageName(String langCode, String regionCode) {
    if (langCode == 'en') {
      return switch (regionCode) {
        'US' => 'Bahasa Inggris AS',
        'GB' || 'UK' => 'Bahasa Inggris UK',
        'AU' => 'Bahasa Inggris AU',
        'IN' => 'Bahasa Inggris India',
        _ => 'Bahasa Inggris',
      };
    }
    final String? mapped = _languageNames[langCode];
    if (mapped != null) return mapped;
    if (langCode.isNotEmpty) {
      return 'Bahasa ${langCode.toUpperCase()}';
    }
    return 'Suara Perangkat';
  }

  static String _formatVariantLabel({
    required String langCode,
    required String code,
  }) {
    // Google Indonesian neural voices (`idc`, `idd`, `ide`, `idf`) read most
    // naturally as "Narator C", "Narator D", etc.
    if (langCode == 'id' && code.length == 3 && code.startsWith('id')) {
      return 'Narator ${code.substring(2).toUpperCase()}';
    }
    return 'Narator ${code.toUpperCase()}';
  }

  static String _extractFallbackVariant(String rawName) {
    final String lower = rawName.toLowerCase();
    if (lower.contains('default') || lower.endsWith('language')) {
      return 'Bawaan';
    }
    final List<String> parts = rawName
        .split(RegExp(r'[-_.\s]+'))
        .where((String p) => p.isNotEmpty)
        .toList(growable: false);
    if (parts.length >= 3) {
      final String candidate = parts.last;
      if (candidate.toLowerCase() != 'local' &&
          candidate.toLowerCase() != 'network' &&
          candidate.length <= 10) {
        return 'Narator ${candidate.toUpperCase()}';
      }
    }
    return 'Bawaan';
  }

  static String _resolveDisplayLocale({
    required String rawLocale,
    required String langCode,
    required String regionCode,
  }) {
    if (rawLocale.isNotEmpty) {
      final List<String> parts = rawLocale.split('-');
      if (parts.length >= 2) {
        return '${_normalizeLangCode(parts[0])}-${parts[1].toUpperCase()}';
      }
      return _normalizeLangCode(parts.first);
    }
    if (langCode.isNotEmpty && regionCode.isNotEmpty) {
      return '$langCode-$regionCode';
    }
    return langCode;
  }
}
