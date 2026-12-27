import 'package:narra/core/constants/app_limits.dart';

const Object _sentinel = Object();

/// Global app chrome theme preference.
enum AppThemeMode {
  dark('dark', 'Dark'),
  light('light', 'Light'),
  system('system', 'System');

  const AppThemeMode(this.storageValue, this.displayLabel);

  final String storageValue;
  final String displayLabel;

  static AppThemeMode fromStorageValue(String? value) {
    final String normalized = (value ?? '').trim().toLowerCase();
    for (final AppThemeMode mode in AppThemeMode.values) {
      if (mode.storageValue == normalized) {
        return mode;
      }
    }
    return AppThemeMode.dark;
  }
}

/// Reader canvas theme preference (PRD Section 5.3 & 8.5).
enum ReaderThemeMode {
  dark('dark', 'Obsidian'),
  light('light', 'Paper'),
  sepia('sepia', 'Sepia');

  const ReaderThemeMode(this.storageValue, this.displayLabel);

  final String storageValue;
  final String displayLabel;

  static ReaderThemeMode fromStorageValue(String? value) {
    final String normalized = (value ?? '').trim().toLowerCase();
    for (final ReaderThemeMode mode in ReaderThemeMode.values) {
      if (mode.storageValue == normalized) {
        return mode;
      }
    }
    return ReaderThemeMode.dark;
  }
}

/// Local single-user preferences stored in `user_settings` (id = 1).
/// Never stores API keys or secrets (PRD Section 8.7).
class UserSettings {
  const UserSettings({
    this.id = defaultId,
    required this.adaptivePacingEnabled,
    required this.baseRate,
    this.selectedVoice,
    required this.pitch,
    required this.appTheme,
    required this.readerTheme,
    required this.fontSize,
    required this.autoScrollEnabled,
    required this.aiAnalysisEnabled,
    required this.aiConsentAccepted,
    this.useGeminiTts = false,
    this.geminiVoiceName = AppLimits.defaultGeminiVoiceName,
    this.readFootnotesAloud = true,
    this.naturalOfflineProsody = true,
    required this.updatedAt,
  });

  static const int defaultId = 1;

  factory UserSettings.defaults({DateTime? updatedAt}) {
    return UserSettings(
      id: defaultId,
      adaptivePacingEnabled: true,
      baseRate: AppLimits.defaultBaseRate,
      selectedVoice: null,
      pitch: AppLimits.defaultPitch,
      appTheme: AppThemeMode.dark,
      readerTheme: ReaderThemeMode.dark,
      fontSize: AppLimits.defaultFontSize,
      autoScrollEnabled: true,
      aiAnalysisEnabled: false,
      aiConsentAccepted: false,
      useGeminiTts: false,
      geminiVoiceName: AppLimits.defaultGeminiVoiceName,
      readFootnotesAloud: true,
      naturalOfflineProsody: true,
      updatedAt: (updatedAt ?? DateTime.now()).toUtc(),
    );
  }

  final int id;
  final bool adaptivePacingEnabled;
  final double baseRate;
  final String? selectedVoice;
  final double pitch;
  final AppThemeMode appTheme;
  final ReaderThemeMode readerTheme;
  final double fontSize;
  final bool autoScrollEnabled;
  final bool aiAnalysisEnabled;
  final bool aiConsentAccepted;
  final bool useGeminiTts;
  final String geminiVoiceName;
  final bool readFootnotesAloud;
  final bool naturalOfflineProsody;
  final DateTime updatedAt;

  UserSettings copyWith({
    int? id,
    bool? adaptivePacingEnabled,
    double? baseRate,
    Object? selectedVoice = _sentinel,
    double? pitch,
    AppThemeMode? appTheme,
    ReaderThemeMode? readerTheme,
    double? fontSize,
    bool? autoScrollEnabled,
    bool? aiAnalysisEnabled,
    bool? aiConsentAccepted,
    bool? useGeminiTts,
    String? geminiVoiceName,
    bool? readFootnotesAloud,
    bool? naturalOfflineProsody,
    DateTime? updatedAt,
  }) {
    return UserSettings(
      id: id ?? this.id,
      adaptivePacingEnabled:
          adaptivePacingEnabled ?? this.adaptivePacingEnabled,
      baseRate: baseRate ?? this.baseRate,
      selectedVoice: identical(selectedVoice, _sentinel)
          ? this.selectedVoice
          : selectedVoice as String?,
      pitch: pitch ?? this.pitch,
      appTheme: appTheme ?? this.appTheme,
      readerTheme: readerTheme ?? this.readerTheme,
      fontSize: fontSize ?? this.fontSize,
      autoScrollEnabled: autoScrollEnabled ?? this.autoScrollEnabled,
      aiAnalysisEnabled: aiAnalysisEnabled ?? this.aiAnalysisEnabled,
      aiConsentAccepted: aiConsentAccepted ?? this.aiConsentAccepted,
      useGeminiTts: useGeminiTts ?? this.useGeminiTts,
      geminiVoiceName: geminiVoiceName ?? this.geminiVoiceName,
      readFootnotesAloud: readFootnotesAloud ?? this.readFootnotesAloud,
      naturalOfflineProsody:
          naturalOfflineProsody ?? this.naturalOfflineProsody,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UserSettings &&
        other.id == id &&
        other.adaptivePacingEnabled == adaptivePacingEnabled &&
        other.baseRate == baseRate &&
        other.selectedVoice == selectedVoice &&
        other.pitch == pitch &&
        other.appTheme == appTheme &&
        other.readerTheme == readerTheme &&
        other.fontSize == fontSize &&
        other.autoScrollEnabled == autoScrollEnabled &&
        other.aiAnalysisEnabled == aiAnalysisEnabled &&
        other.aiConsentAccepted == aiConsentAccepted &&
        other.useGeminiTts == useGeminiTts &&
        other.geminiVoiceName == geminiVoiceName &&
        other.readFootnotesAloud == readFootnotesAloud &&
        other.naturalOfflineProsody == naturalOfflineProsody &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    adaptivePacingEnabled,
    baseRate,
    selectedVoice,
    pitch,
    appTheme,
    readerTheme,
    fontSize,
    autoScrollEnabled,
    aiAnalysisEnabled,
    aiConsentAccepted,
    useGeminiTts,
    geminiVoiceName,
    readFootnotesAloud,
    naturalOfflineProsody,
    updatedAt,
  );

  @override
  String toString() =>
      'UserSettings(id: $id, adaptive: $adaptivePacingEnabled, rate: $baseRate, geminiTts: $useGeminiTts/$geminiVoiceName, footnotes: $readFootnotesAloud, prosody: $naturalOfflineProsody, appTheme: ${appTheme.storageValue}, readerTheme: ${readerTheme.storageValue})';
}
