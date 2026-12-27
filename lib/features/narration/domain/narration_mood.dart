/// Narrative mood categories defined in PRD Section 6.2 & 6.3.
enum NarrationMood {
  calm('calm', 'Calm'),
  dialogue('dialogue', 'Dialogue'),
  romantic('romantic', 'Romantic'),
  tense('tense', 'Tense'),
  action('action', 'Action'),
  emotional('emotional', 'Emotional'),
  unknown('unknown', 'Neutral');

  const NarrationMood(this.storageValue, this.displayLabel);

  final String storageValue;
  final String displayLabel;

  static NarrationMood fromStorageValue(String? value) {
    if (value == null) return NarrationMood.unknown;
    final String normalized = value.trim().toLowerCase();
    for (final NarrationMood mood in NarrationMood.values) {
      if (mood.storageValue == normalized) {
        return mood;
      }
    }
    return NarrationMood.unknown;
  }
}

/// Origin of a segment's pacing metadata (PRD Section 6.2).
enum NarrationSource {
  ruleBased('rule_based', 'Rule-based'),
  ai('ai', 'AI Assisted'),
  manual('manual', 'Manual Override'),
  fallback('fallback', 'Fallback');

  const NarrationSource(this.storageValue, this.displayLabel);

  final String storageValue;
  final String displayLabel;

  static NarrationSource fromStorageValue(String? value) {
    if (value == null) return NarrationSource.fallback;
    final String normalized = value.trim().toLowerCase();
    for (final NarrationSource source in NarrationSource.values) {
      if (source.storageValue == normalized) {
        return source;
      }
    }
    return NarrationSource.fallback;
  }
}
