import 'package:flutter_test/flutter_test.dart';
import 'package:narra/core/utils/language_detector.dart';

void main() {
  group('LanguageDetector.detectFromText', () {
    test('detects Indonesian novel prose and dialogue (Sisi Tergelap Surga / ID A Game of Thrones)', () {
      const String indonesianGameOfThrones =
          '“Kita harus kembali,” Gared mendesak ketika hutan mulai gelap di sekitar mereka. '
          '“Orang-orang liar itu sudah mati dan dingin tidak akan menunggu kita.”';

      const String sisiTergelapSurga =
          'Hujan turun pelan menyusuri gang sempit di belakang pasar malam. '
          'Aku menatap jendela kecil itu sambil mengingat kembali semua janji yang pernah ia ucapkan.';

      expect(
        LanguageDetector.detectFromText(indonesianGameOfThrones),
        BookLanguage.indonesian,
      );
      expect(
        LanguageDetector.detectFromText(sisiTergelapSurga),
        BookLanguage.indonesian,
      );
      expect(BookLanguage.indonesian.bcp47Locale, 'id-ID');
    });

    test('detects English novel prose and dialogue', () {
      const String englishProse =
          '"We should start back," Gared urged as the woods began to grow dark around them. '
          'The wildlings were dead, and he did not want to linger when night fell across the ridge.';

      expect(
        LanguageDetector.detectFromText(englishProse),
        BookLanguage.english,
      );
      expect(BookLanguage.english.bcp47Locale, 'en-US');
    });

    test('handles mixed dialogue containing English loanwords inside Indonesian prose', () {
      const String mixedIndonesian =
          'Dia membuka laptop lalu mengecek email dan deadline proyek yang harus selesai malam ini. '
          '“Jangan khawatir, semua file sudah saya simpan dengan aman,” katanya sambil tersenyum.';

      expect(
        LanguageDetector.detectFromText(mixedIndonesian),
        BookLanguage.indonesian,
      );

      const String mixedEnglish =
          '"Terima kasih," she whispered softly, though she knew the harbor ferry would not return until morning '
          'and their luggage was still waiting at the station.';

      expect(
        LanguageDetector.detectFromText(mixedEnglish),
        BookLanguage.english,
      );
    });

    test('defaults to Indonesian on empty, whitespace, or tied/neutral input', () {
      expect(LanguageDetector.detectFromText(''), BookLanguage.indonesian);
      expect(LanguageDetector.detectFromText('   \n\t  '), BookLanguage.indonesian);
      expect(LanguageDetector.detectFromText('12345 — ...'), BookLanguage.indonesian);
    });
  });

  group('LanguageDetector.detectFromSegments', () {
    test('samples up to maxSegments non-empty segments cleanly', () {
      final BookLanguage detectedEn = LanguageDetector.detectFromSegments(
        <String>[
          '   ',
          'Chapter One',
          'The winter wind swept through the valley.',
          'They had traveled since dawn without seeing another soul.',
          '"We should rest before it gets dark," she whispered.',
        ],
        maxSegments: 8,
      );
      expect(detectedEn, BookLanguage.english);

      final BookLanguage detectedId = LanguageDetector.detectFromSegments(
        <String>[
          '',
          'Bab Pertama',
          'Angin malam bertiup kencang melewati lembah yang sunyi.',
          'Mereka telah berjalan sejak pagi tanpa bertemu siapa pun.',
        ],
        maxSegments: 8,
      );
      expect(detectedId, BookLanguage.indonesian);

      expect(
        LanguageDetector.detectFromSegments(const <String>[]),
        BookLanguage.indonesian,
      );
    });
  });
}
