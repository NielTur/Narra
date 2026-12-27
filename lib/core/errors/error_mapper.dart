import 'dart:async';
import 'dart:io';

import 'package:narra/core/constants/app_limits.dart';
import 'package:narra/core/errors/app_exception.dart';

/// User-facing error representation pairing a clear problem statement with
/// an actionable recovery suggestion (PRD Section 13).
class UserFacingError {
  const UserFacingError({
    required this.title,
    required this.message,
    required this.recoverySuggestion,
    this.isRetryable = true,
  });

  final String title;
  final String message;
  final String recoverySuggestion;
  final bool isRetryable;

  String get fullDescription => '$message $recoverySuggestion';
}

/// Maps internal [AppException]s and raw runtime errors to [UserFacingError]s.
abstract final class ErrorMapper {
  static UserFacingError toUserFacingError(Object error) {
    if (error is PdfNoTextException) {
      return const UserFacingError(
        title: 'No readable text found',
        message:
            'This PDF appears to contain scanned images without a text layer. OCR is not yet supported in this version of NARRA.',
        recoverySuggestion:
            'Try importing a text-based PDF or converting the file with an OCR tool first.',
        isRetryable: false,
      );
    }

    if (error is PdfEncryptedException) {
      return const UserFacingError(
        title: 'Protected PDF',
        message:
            'This PDF is encrypted or password-protected and cannot be opened by NARRA.',
        recoverySuggestion:
            'Choose an unprotected copy of the document that you have permission to read.',
        isRetryable: false,
      );
    }

    if (error is PdfImportException) {
      return switch (error.reason) {
        PdfImportErrorReason.unsupportedFormat => const UserFacingError(
          title: 'Unsupported file',
          message: 'Only standard PDF (.pdf) documents can be imported.',
          recoverySuggestion: 'Select a valid PDF file from your device.',
          isRetryable: false,
        ),
        PdfImportErrorReason.fileNotFound => const UserFacingError(
          title: 'File unavailable',
          message: 'The selected PDF file could not be accessed.',
          recoverySuggestion:
              'Check that the file is downloaded locally on your device and try again.',
        ),
        PdfImportErrorReason.fileTooLarge => const UserFacingError(
          title: 'PDF exceeds size limit',
          message:
              'This PDF is larger than the ${AppLimits.pdfHardLimitMb} MB maximum limit.',
          recoverySuggestion:
              'Split the document into smaller parts or compress it before importing.',
          isRetryable: false,
        ),
        PdfImportErrorReason.corrupted => const UserFacingError(
          title: 'Damaged PDF',
          message: 'This PDF appears to be corrupted or unreadable.',
          recoverySuggestion:
              'Verify that the file opens in another PDF viewer or re-download it.',
        ),
        PdfImportErrorReason.extractionFailed => const UserFacingError(
          title: 'Text extraction failed',
          message: 'NARRA could not finish extracting text from this PDF.',
          recoverySuggestion:
              'Retry the import, or try a different copy of the PDF.',
        ),
        PdfImportErrorReason.unknown => const UserFacingError(
          title: 'Import failed',
          message: 'Something went wrong while importing this PDF.',
          recoverySuggestion: 'Please try importing the file again.',
        ),
      };
    }

    if (error is TtsException) {
      return const UserFacingError(
        title: 'Narration engine unavailable',
        message: 'Android Text-to-Speech could not start or continue playback.',
        recoverySuggestion:
            'Check your device TTS settings and installed voices, then try pressing Play again.',
      );
    }

    if (error is StorageException) {
      return const UserFacingError(
        title: 'Local storage error',
        message: 'NARRA could not save or read local book data.',
        recoverySuggestion:
            'Ensure your device has free storage space and try again.',
      );
    }

    if (error is AiAnalysisException) {
      if (error.isNetworkError) {
        return const UserFacingError(
          title: 'No internet connection',
          message:
              'AI pacing analysis requires an active internet connection.',
          recoverySuggestion:
              'Local rule-based Adaptive Pacing will continue working offline.',
        );
      }
      if (error.isQuotaOrRateLimit) {
        return const UserFacingError(
          title: 'AI quota reached',
          message:
              'The Gemini API quota or rate limit was exceeded for this request.',
          recoverySuggestion:
              'Wait a moment before retrying, or continue using local rule-based pacing.',
        );
      }
      return const UserFacingError(
        title: 'AI analysis unavailable',
        message:
            'NARRA could not complete AI pacing analysis and fell back to local pacing.',
        recoverySuggestion:
            'Check your Gemini API key in Settings or continue reading with local pacing.',
      );
    }

    if (error is FileSystemException) {
      return const UserFacingError(
        title: 'File access error',
        message: 'A local file operation failed while accessing your library.',
        recoverySuggestion:
            'Check available storage space and re-try the action.',
      );
    }

    if (error is TimeoutException) {
      return const UserFacingError(
        title: 'Operation timed out',
        message: 'The requested action took too long to complete.',
        recoverySuggestion: 'Please try again in a moment.',
      );
    }

    return const UserFacingError(
      title: 'Unexpected error',
      message: 'Something went wrong while completing your request.',
      recoverySuggestion: 'Please try again.',
    );
  }
}
