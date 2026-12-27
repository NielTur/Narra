import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:narra/features/narration/data/wav_encoder.dart';

void main() {
  group('WavEncoder', () {
    test('prepends valid 44-byte RIFF/WAVE header for raw 16-bit mono PCM', () {
      final Uint8List pcm = Uint8List.fromList(<int>[
        0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
      ]);

      final Uint8List wav = WavEncoder.ensureWavBytes(
        pcm,
        mimeType: 'audio/L16;codec=pcm;rate=24000',
      );

      expect(wav.length, WavEncoder.wavHeaderBytes + pcm.length);
      expect(WavEncoder.hasRiffHeader(wav), isTrue);

      final ByteData header = ByteData.sublistView(wav, 0, 44);
      // "RIFF" ... "WAVE"
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(header.getUint32(4, Endian.little), 36 + pcm.length);
      expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');

      // "fmt " chunk: PCM (1), mono (1), 24000 Hz, 48000 byteRate, align 2, 16-bit
      expect(String.fromCharCodes(wav.sublist(12, 16)), 'fmt ');
      expect(header.getUint32(16, Endian.little), 16);
      expect(header.getUint16(20, Endian.little), 1);
      expect(header.getUint16(22, Endian.little), 1);
      expect(header.getUint32(24, Endian.little), 24000);
      expect(header.getUint32(28, Endian.little), 48000);
      expect(header.getUint16(32, Endian.little), 2);
      expect(header.getUint16(34, Endian.little), 16);

      // "data" chunk + exact PCM payload
      expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');
      expect(header.getUint32(40, Endian.little), pcm.length);
      expect(wav.sublist(44), equals(pcm));
    });

    test('parses custom sample rate from mimeType and falls back to 24000 Hz', () {
      final Uint8List pcm = Uint8List.fromList(<int>[10, 20, 30, 40]);

      final Uint8List wav16k = WavEncoder.ensureWavBytes(
        pcm,
        mimeType: 'audio/pcm; rate=16000',
      );
      final ByteData h16k = ByteData.sublistView(wav16k, 0, 44);
      expect(h16k.getUint32(24, Endian.little), 16000);
      expect(h16k.getUint32(28, Endian.little), 32000);

      final Uint8List wavDefault = WavEncoder.ensureWavBytes(pcm);
      final ByteData hDefault = ByteData.sublistView(wavDefault, 0, 44);
      expect(hDefault.getUint32(24, Endian.little), 24000);
    });

    test('passes through bytes already framed as RIFF or compressed audio mime types', () {
      final Uint8List fakeWav = WavEncoder.ensureWavBytes(
        Uint8List.fromList(<int>[1, 2, 3, 4]),
      );
      final Uint8List unchangedRiff = WavEncoder.ensureWavBytes(
        fakeWav,
        mimeType: 'audio/L16;rate=24000',
      );
      expect(identical(unchangedRiff, fakeWav), isTrue);

      final Uint8List mp3Bytes = Uint8List.fromList(<int>[0x49, 0x44, 0x33, 0x03]);
      final Uint8List unchangedMp3 = WavEncoder.ensureWavBytes(
        mp3Bytes,
        mimeType: 'audio/mpeg',
      );
      expect(identical(unchangedMp3, mp3Bytes), isTrue);

      final Uint8List oggBytes = Uint8List.fromList(<int>[0x4F, 0x67, 0x67, 0x53]);
      final Uint8List unchangedOgg = WavEncoder.ensureWavBytes(
        oggBytes,
        mimeType: 'audio/ogg; codecs=opus',
      );
      expect(identical(unchangedOgg, oggBytes), isTrue);
    });

    test('handles empty input safely', () {
      final Uint8List empty = Uint8List(0);
      expect(WavEncoder.ensureWavBytes(empty), isEmpty);
    });

    test('clamps odd raw 16-bit PCM byte lengths to even sample boundary', () {
      final Uint8List oddPcm = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
      final Uint8List wav = WavEncoder.ensureWavBytes(
        oddPcm,
        mimeType: 'audio/L16;codec=pcm;rate=24000',
      );
      expect(wav.length, WavEncoder.wavHeaderBytes + 4);
      final ByteData header = ByteData.sublistView(wav, 0, 44);
      expect(header.getUint32(4, Endian.little), 36 + 4);
      expect(header.getUint32(40, Endian.little), 4);
      expect(wav.sublist(44), equals(<int>[1, 2, 3, 4]));

      // Single trailing byte cannot form a 16-bit sample -> empty output.
      expect(
        WavEncoder.ensureWavBytes(Uint8List.fromList(<int>[0x7F])),
        isEmpty,
      );
    });
  });
}
