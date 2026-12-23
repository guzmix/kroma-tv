import 'package:flutter/foundation.dart';

/// Lightweight app logger used instead of silent `catch` blocks.
///
/// Messages go through [debugPrint] so they appear in Flutter / IDE logs
/// without using `print` (which the analyzer flags). Secrets must never be
/// interpolated into [message] or [error].
class AppLog {
  AppLog._();

  static void debug(String message) {
    debugPrint('[KromaTV] $message');
  }

  static void warn(String message, [Object? error, StackTrace? stackTrace]) {
    final suffix = error == null ? '' : ': $error';
    debugPrint('[KromaTV] $message$suffix');
    if (stackTrace != null && kDebugMode) {
      debugPrint('$stackTrace');
    }
  }

  /// Records a swallowed error while preserving the caller's fallback path.
  static void swallowed(
    String context,
    Object error, [
    StackTrace? stackTrace,
  ]) {
    warn(context, error, stackTrace);
  }
}
