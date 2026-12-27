import 'package:flutter_test/flutter_test.dart';
import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/utils/language_detector.dart';
import 'package:narra/features/narration/data/prosody_chunker.dart';
import 'package:narra/features/narration/data/tts_adapter.dart';
import 'package:narra/features/narration/domain/narration_mood.dart';

void main() {
  group('ProsodyChunker', () {
    test(
      'splits sentences, questions, exclamations, ellipses, and dialogue with exact offsets',
      () {
        const String paragraph =
            '“Kita harus kembali!” seru Gared. Apakah mereka mendengarnya? Sunyi mencekam... Angin bertiup pelan.';

        final List<ProsodyChunk> chunks = ProsodyChunker.chunk(paragraph);
        expect(chunks.length, 5);
        expect(chunks.first.text, '“Kita harus kembali!”');
        expect(chunks[1].text, 'seru Gared.');

        for (final ProsodyChunk c in chunks) {
          expect(
            paragraph.substring(c.startOffset, c.endOffset),
            c.text,
            reason: 'Offset mismatch for chunk: $c',
          );
          expect(
            c.rateDelta,
            inInclusiveRange(
              -ProsodyChunker.maxRateDelta,
              ProsodyChunker.maxRateDelta,
            ),
          );
          expect(
            c.pitchDelta,
            inInclusiveRange(
              AppLimits.minPitchAdjustment,
              AppLimits.maxPitchAdjustment,
            ),
          );
          expect(
            c.pauseAfterMs,
            inInclusiveRange(AppLimits.minPauseMs, AppLimits.maxPauseMs),
          );
        }

        // Question chunk: pitchDelta +0.06, pauseAfterMs 230
        final ProsodyChunk question = chunks.firstWhere(
          (ProsodyChunk c) => c.text.endsWith('?'),
        );
        expect(question.pitchDelta, closeTo(0.06, 1e-6));
        expect(question.pauseAfterMs, 230);

        // Ellipsis chunk: rateDelta -0.06, pauseAfterMs 350
        final ProsodyChunk ellipsis = chunks.firstWhere(
          (ProsodyChunk c) => c.text.endsWith('...'),
        );
        expect(ellipsis.rateDelta, closeTo(-0.06, 1e-6));
        expect(ellipsis.pauseAfterMs, 350);

        // Descriptive narrative period chunk: rateDelta -0.03, pauseAfterMs 185
        final ProsodyChunk standard = chunks.last;
        expect(standard.text, 'Angin bertiup pelan.');
        expect(standard.rateDelta, closeTo(-0.03, 1e-6));
        expect(standard.pauseAfterMs, 185);
      },
    );

    test(
      'applies expressive storytelling contrast for exclamation, dialogue, and mood touches within AppLimits',
      () {
        final ProsodyChunk exclaim = ProsodyChunker.chunk('Awas panah!').single;
        expect(exclaim.rateDelta, closeTo(0.05, 1e-6));
        expect(exclaim.pitchDelta, closeTo(0.04, 1e-6));
        expect(exclaim.pauseAfterMs, 240);

        final ProsodyChunk dialogue =
            ProsodyChunker.chunk('“Aku tidak takut.”').single;
        expect(dialogue.rateDelta, closeTo(0.03, 1e-6));
        expect(dialogue.pitchDelta, closeTo(0.04, 1e-6));
        expect(dialogue.pauseAfterMs, 210);

        final ProsodyChunk romantic = ProsodyChunker.chunk(
          'Cahaya senja menyentuh bahunya dengan lembut.',
          mood: NarrationMood.romantic,
        ).single;
        expect(romantic.pitchDelta, closeTo(-0.03, 1e-6));

        final ProsodyChunk tense = ProsodyChunker.chunk(
          'Langkah berat itu berhenti tepat di balik pintu.',
          mood: NarrationMood.tense,
        ).single;
        expect(tense.pauseAfterMs, 225); // 185 + 40ms tense touch
      },
    );

    test(
      'splits long narrative sentences (>110 chars) at clause pauses with subtle breath pauses and exact offsets',
      () {
        const String longSentence =
            'Di tengah malam yang dingin di balik dinding es utara, angin berdesir melewati pepohonan pinus tua — membawa aroma salju yang tajam, dan membuat para penjaga mempererat jubah hitam mereka.';

        expect(longSentence.length, greaterThan(110));
        final List<ProsodyChunk> chunks = ProsodyChunker.chunk(longSentence);
        expect(chunks.length, greaterThanOrEqualTo(2));

        for (final ProsodyChunk c in chunks) {
          expect(
            longSentence.substring(c.startOffset, c.endOffset),
            c.text,
            reason: 'Offset mismatch on clause split: $c',
          );
          expect(c.rateDelta, closeTo(-0.03, 1e-6));
        }

        // Mid-sentence clause chunk gets subtle 100-120ms breath pause.
        expect(chunks.first.pauseAfterMs, inInclusiveRange(100, 120));
        // Final clause ends the descriptive sentence cleanly.
        expect(chunks.last.pauseAfterMs, 185);
      },
    );

    test('preserves abbreviations and decimals without false sentence breaks', () {
      const String text =
          'Dr. Arga mencatat suhu 3.5 derajat di Hal. 12. Lalu ia pergi.';
      final List<ProsodyChunk> chunks = ProsodyChunker.chunk(text);
      expect(chunks.length, 2);
      expect(
        chunks[0].text,
        'Dr. Arga mencatat suhu 3.5 derajat di Hal. 12.',
      );
      expect(chunks[1].text, 'Lalu ia pergi.');
      expect(
        text.substring(chunks[0].startOffset, chunks[0].endOffset),
        chunks[0].text,
      );
      expect(
        text.substring(chunks[1].startOffset, chunks[1].endOffset),
        chunks[1].text,
      );
    });
  });

  group('TtsVoiceRanker', () {
    test(
      'selects best matching neural/HD voice for Indonesian and English books and sorts recommended voices first',
      () {
        const List<TtsVoiceInfo> voices = <TtsVoiceInfo>[
          TtsVoiceInfo(name: 'en-us-legacy-espeak', locale: 'en-US'),
          TtsVoiceInfo(name: 'id-id-x-dfz-local', locale: 'id-ID'),
          TtsVoiceInfo(name: 'id-id-x-idc-network', locale: 'id-ID'),
          TtsVoiceInfo(name: 'en-us-x-sfg-network', locale: 'en-US'),
          TtsVoiceInfo(name: 'id-id-default', locale: 'id-ID'),
        ];

        final TtsVoiceInfo? bestId = TtsVoiceRanker.selectBestVoice(
          voices,
          BookLanguage.indonesian,
        );
        expect(bestId?.name, 'id-id-x-idc-network');

        final TtsVoiceInfo? bestEn = TtsVoiceRanker.selectBestVoice(
          voices,
          BookLanguage.english,
        );
        expect(bestEn?.name, 'en-us-x-sfg-network');

        expect(TtsVoiceRanker.isRecommendedVoice(voices[1]), isTrue);
        expect(TtsVoiceRanker.isRecommendedVoice(voices[2]), isTrue);
        expect(TtsVoiceRanker.isRecommendedVoice(voices[0]), isFalse);
        expect(TtsVoiceRanker.isRecommendedVoice(voices[4]), isFalse);

        final List<TtsVoiceInfo> sorted = TtsVoiceRanker.sortVoicesForPicker(
          voices,
        );
        expect(TtsVoiceRanker.isRecommendedVoice(sorted.first), isTrue);
        expect(TtsVoiceRanker.isRecommendedVoice(sorted.last), isFalse);
      },
    );
  });
}
