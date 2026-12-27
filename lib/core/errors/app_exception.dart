/// Categorizes specific PDF import failures for clearer recovery guidance.
enum PdfImportErrorReason {
  unsupportedFormat,
  fileNotFound,
  fileTooLarge,
  corrupted,
  extractionFailed,
  unknown,
}

/// Sealed application exception hierarchy for NARRA.
sealed class AppException implements Exception {
  const AppException(
    this.message, {
    this.cause,
    this.stackTrace,
  });

  final String message;
  final Object? cause;
  final StackTrace? stackTrace;

  @override
  String toString() => '$runtimeType: $message';
}

/// Raised when a PDF cannot be selected, validated, copied, or parsed.
final class PdfImportException extends AppException {
  const PdfImportException(
    super.message, {
    this.reason = PdfImportErrorReason.unknown,
    super.cause,
    super.stackTrace,
  });

  final PdfImportErrorReason reason;
}

/// Raised when a PDF contains no extractable text layer (e.g. scanned images).
/// Per PRD 14.5, NARRA must explain that OCR is not yet supported in MVP.
final class PdfNoTextException extends AppException {
  const PdfNoTextException([
    super.message = 'PDF does not contain an extractable text layer.',
  ]);
}

/// Raised when a PDF is encrypted, password-protected, or DRM-restricted.
final class PdfEncryptedException extends AppException {
  const PdfEncryptedException([
    super.message = 'PDF is password-protected or encrypted.',
  ]);
}

/// Raised when SQLite, file vault, or secure storage operations fail.
final class StorageException extends AppException {
  const StorageException(
    super.message, {
    super.cause,
    super.stackTrace,
  });
}

/// Raised when Android TTS engine initialization, voice setup, or playback fails.
final class TtsException extends AppException {
  const TtsException(
    super.message, {
    super.cause,
    super.stackTrace,
  });
}

/// Raised when optional AI story analysis fails (network, key, quota, schema).
final class AiAnalysisException extends AppException {
  const AiAnalysisException(
    super.message, {
    this.isQuotaOrRateLimit = false,
    this.isNetworkError = false,
    this.isTimeout = false,
    this.httpStatusCode,
    super.cause,
    super.stackTrace,
  });

  final bool isQuotaOrRateLimit;
  final bool isNetworkError;
  final bool isTimeout;
  final int? httpStatusCode;
}
