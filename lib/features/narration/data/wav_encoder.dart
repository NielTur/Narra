import 'dart:typed_data';

/// Pure-Dart WAV container helper for Gemini TTS audio payloads.
///
/// Gemini `generateContent` audio responses may return either a ready-to-play
/// encoded container (`audio/wav`, `audio/mpeg`, `audio/ogg`, etc.) or raw
/// signed 16-bit little-endian mono PCM (`audio/L16;codec=pcm;rate=24000`).
/// [ensureWavBytes] passes encoded containers through untouched and prepends a
/// standard 44-byte RIFF/WAVE header whenever raw PCM bytes are received.
abstract final class WavEncoder {
  static const int defaultSampleRate = 24000;
  static const int defaultChannels = 1;
  static const int defaultBitsPerSample = 16;
  static const int wavHeaderBytes = 44;

  static final RegExp _rateParamRegex = RegExp(
    r'(?:^|[;\s])rate\s*=\s*(\d+)',
    caseSensitive: false,
  );

  static const Set<String> _passthroughMimeTypes = <String>{
    'audio/wav',
    'audio/x-wav',
    'audio/wave',
    'audio/mpeg',
    'audio/mp3',
    'audio/ogg',
    'audio/opus',
    'audio/webm',
    'audio/mp4',
    'audio/aac',
    'audio/flac',
  };

  /// Returns `true` if [bytes] begins with the ASCII `RIFF` magic header.
  static bool hasRiffHeader(Uint8List bytes) {
    return bytes.length >= 4 &&
        bytes[0] == 0x52 && // R
        bytes[1] == 0x49 && // I
        bytes[2] == 0x46 && // F
        bytes[3] == 0x46; // F
  }

  /// Extracts `rate=<digits>` from [mimeType], falling back to [defaultRate]
  /// if absent or invalid.
  static int parseSampleRate(
    String? mimeType, {
    int defaultRate = defaultSampleRate,
  }) {
    if (mimeType == null || mimeType.trim().isEmpty) return defaultRate;
    final RegExpMatch? match = _rateParamRegex.firstMatch(mimeType);
    if (match == null) return defaultRate;
    final int? parsed = int.tryParse(match.group(1)!);
    if (parsed == null || parsed < 8000 || parsed > 192000) {
      return defaultRate;
    }
    return parsed;
  }

  /// Ensures [rawBytes] can be played directly as a standard audio file.
  ///
  /// - If [rawBytes] already begins with `RIFF` or [mimeType] identifies an
  ///   already-framed format (WAV, MP3, OGG, etc.), returns [rawBytes] as-is.
  /// - Otherwise treats [rawBytes] as 16-bit LE mono PCM and prepends a valid
  ///   44-byte RIFF/WAVE header using the sample rate parsed from [mimeType]
  ///   (default `24000` Hz).
  static Uint8List ensureWavBytes(
    Uint8List rawBytes, {
    String? mimeType,
    int channels = defaultChannels,
    int bitsPerSample = defaultBitsPerSample,
  }) {
    if (rawBytes.isEmpty) return rawBytes;
    if (hasRiffHeader(rawBytes)) return rawBytes;

    final String baseMime = _extractBaseMime(mimeType);
    if (_passthroughMimeTypes.contains(baseMime)) {
      return rawBytes;
    }

    final int sampleRate = parseSampleRate(mimeType);
    final int safeChannels = channels < 1 ? defaultChannels : channels;
    final int safeBits = bitsPerSample < 8 ? defaultBitsPerSample : bitsPerSample;
    final int byteRate = sampleRate * safeChannels * (safeBits ~/ 8);
    final int blockAlign = safeChannels * (safeBits ~/ 8);
    // 16-bit PCM frames must have an even byte length.
    final int dataLength = safeBits == 16
        ? (rawBytes.length & ~1)
        : rawBytes.length;
    if (dataLength <= 0) return Uint8List(0);

    final Uint8List out = Uint8List(wavHeaderBytes + dataLength);
    final ByteData header = ByteData.sublistView(out, 0, wavHeaderBytes);

    // ChunkID: "RIFF"
    out[0] = 0x52;
    out[1] = 0x49;
    out[2] = 0x46;
    out[3] = 0x46;
    // ChunkSize: 36 + Subchunk2Size (LE)
    header.setUint32(4, 36 + dataLength, Endian.little);
    // Format: "WAVE"
    out[8] = 0x57;
    out[9] = 0x41;
    out[10] = 0x56;
    out[11] = 0x45;

    // Subchunk1ID: "fmt "
    out[12] = 0x66;
    out[13] = 0x6D;
    out[14] = 0x74;
    out[15] = 0x20;
    // Subchunk1Size: 16 for PCM (LE)
    header.setUint32(16, 16, Endian.little);
    // AudioFormat: 1 = PCM (LE)
    header.setUint16(20, 1, Endian.little);
    // NumChannels (LE)
    header.setUint16(22, safeChannels, Endian.little);
    // SampleRate (LE)
    header.setUint32(24, sampleRate, Endian.little);
    // ByteRate (LE)
    header.setUint32(28, byteRate, Endian.little);
    // BlockAlign (LE)
    header.setUint16(32, blockAlign, Endian.little);
    // BitsPerSample (LE)
    header.setUint16(34, safeBits, Endian.little);

    // Subchunk2ID: "data"
    out[36] = 0x64;
    out[37] = 0x61;
    out[38] = 0x74;
    out[39] = 0x61;
    // Subchunk2Size: NumSamples * NumChannels * BitsPerSample / 8 (LE)
    header.setUint32(40, dataLength, Endian.little);

    out.setRange(wavHeaderBytes, wavHeaderBytes + dataLength, rawBytes);
    return out;
  }

  static String _extractBaseMime(String? mimeType) {
    if (mimeType == null) return '';
    final int semi = mimeType.indexOf(';');
    final String base = semi >= 0 ? mimeType.substring(0, semi) : mimeType;
    return base.trim().toLowerCase();
  }
}
