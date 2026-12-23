import 'app_log.dart';
import 'secret_box.dart';

/// Detects and protects Xtream / M3U credentials embedded in URLs or maps.
class XtreamCredentialCodec {
  XtreamCredentialCodec._();

  static final RegExp _passwordQuery = RegExp(
    r'(?:^|[?&])(password|pass|pwd)=',
    caseSensitive: false,
  );

  static bool containsCredentials(String? value) {
    if (value == null) return false;
    final raw = value.trim();
    if (raw.isEmpty || SecretBox.isEncrypted(raw)) return false;
    if (_passwordQuery.hasMatch(raw)) return true;
    final uri = Uri.tryParse(raw);
    if (uri == null) return false;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.length >= 3) {
      final head = segments.first.toLowerCase();
      if (head == 'live' || head == 'movie' || head == 'series') {
        return segments[2].isNotEmpty;
      }
      // Bare Xtream live URLs: /username/password/streamId[.ts]
      if (segments.length == 3 &&
          int.tryParse(segments[2].split('.').first) != null) {
        return segments[1].isNotEmpty;
      }
    }
    return false;
  }

  static Future<String?> protectLocal(String? value) async {
    if (value == null || value.isEmpty) return value;
    if (!containsCredentials(value) && !SecretBox.isEncrypted(value)) {
      return value;
    }
    return SecretBox.encryptNullable(value);
  }

  static Future<String?> revealLocal(String? value) async {
    return SecretBox.decryptNullable(value);
  }

  static String? protectCloud(String? value, String userId) {
    if (value == null || value.isEmpty) return value;
    if (!containsCredentials(value) && !SecretBox.isEncrypted(value)) {
      return value;
    }
    if (SecretBox.isEncrypted(value)) return value;
    return SecretBox.encryptForCloud(value, userId);
  }

  static String? revealCloud(String? value, String userId) {
    if (value == null || value.isEmpty) return value;
    if (!SecretBox.isEncrypted(value)) return value;
    if (userId.trim().isEmpty) return value;
    try {
      return SecretBox.decryptForCloud(value, userId);
    } catch (e, st) {
      // Legacy / foreign ciphertext: keep the stored value rather than crash sync.
      AppLog.swallowed(
        'Cloud credential decrypt failed; keeping stored value',
        e,
        st,
      );
      return value;
    }
  }
}
