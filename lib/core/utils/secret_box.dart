import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Authenticated local encryption for IPTV secrets (HMAC-SHA256 stream + MAC).
///
/// Ciphertext is stored as `enc:v1:` + base64url(iv | mac | ciphertext).
/// Values without that prefix are treated as legacy plaintext so existing
/// databases and cloud rows keep working until the next write/migration.
class SecretBox {
  SecretBox._();

  static const String prefix = 'enc:v1:';
  static const String _prefKey = 'kroma_secret_box_key_v1';
  static const String _cloudPepper = 'kroma-tv-cloud-secret-v1';

  static List<int>? _cachedDeviceKey;
  static final Random _rng = Random.secure();

  static bool isEncrypted(String? value) =>
      value != null && value.startsWith(prefix);

  static Future<String?> encryptNullable(String? plaintext) async {
    if (plaintext == null || plaintext.isEmpty) return plaintext;
    if (isEncrypted(plaintext)) return plaintext;
    return encrypt(plaintext);
  }

  static Future<String?> decryptNullable(String? stored) async {
    if (stored == null || stored.isEmpty) return stored;
    if (!isEncrypted(stored)) return stored;
    return decrypt(stored);
  }

  static Future<String> encrypt(String plaintext) async {
    return encryptWithKey(plaintext, await deviceKey());
  }

  static Future<String> decrypt(String stored) async {
    return decryptWithKey(stored, await deviceKey());
  }

  static String encryptForCloud(String plaintext, String userId) {
    if (plaintext.isEmpty || isEncrypted(plaintext)) return plaintext;
    return encryptWithKey(plaintext, cloudKeyForUser(userId));
  }

  static String decryptForCloud(String stored, String userId) {
    if (stored.isEmpty || !isEncrypted(stored)) return stored;
    return decryptWithKey(stored, cloudKeyForUser(userId));
  }

  static String? encryptNullableForCloud(String? plaintext, String userId) {
    if (plaintext == null || plaintext.isEmpty) return plaintext;
    return encryptForCloud(plaintext, userId);
  }

  static String? decryptNullableForCloud(String? stored, String userId) {
    if (stored == null || stored.isEmpty) return stored;
    return decryptForCloud(stored, userId);
  }

  static List<int> cloudKeyForUser(String userId) {
    return Hmac(
      sha256,
      utf8.encode(_cloudPepper),
    ).convert(utf8.encode(userId.trim())).bytes;
  }

  static String encryptWithKey(String plaintext, List<int> masterKey) {
    final keys = _deriveKeys(masterKey);
    final iv = _randomBytes(16);
    final plainBytes = utf8.encode(plaintext);
    final cipher = _xorKeystream(plainBytes, keys.enc, iv);
    final mac = Hmac(sha256, keys.mac).convert([...iv, ...cipher]).bytes;
    return '$prefix${base64Url.encode([...iv, ...mac, ...cipher])}';
  }

  static String decryptWithKey(String stored, List<int> masterKey) {
    if (!isEncrypted(stored)) return stored;
    final raw = base64Url.decode(stored.substring(prefix.length));
    if (raw.length < 16 + 32) {
      throw const FormatException('Invalid SecretBox payload');
    }
    final iv = raw.sublist(0, 16);
    final mac = raw.sublist(16, 48);
    final cipher = raw.sublist(48);
    final keys = _deriveKeys(masterKey);
    final expected = Hmac(sha256, keys.mac).convert([...iv, ...cipher]).bytes;
    if (!_constantTimeEquals(mac, expected)) {
      throw const FormatException('SecretBox MAC mismatch');
    }
    return utf8.decode(_xorKeystream(cipher, keys.enc, iv));
  }

  static Future<List<int>> deviceKey() async {
    if (_cachedDeviceKey != null) return _cachedDeviceKey!;
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      _cachedDeviceKey = sha256
          .convert(utf8.encode('kroma-tv-test-device-key'))
          .bytes;
      return _cachedDeviceKey!;
    }
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_prefKey);
    if (existing != null && existing.isNotEmpty) {
      _cachedDeviceKey = base64Url.decode(existing);
      return _cachedDeviceKey!;
    }
    final generated = _randomBytes(32);
    await prefs.setString(_prefKey, base64Url.encode(generated));
    _cachedDeviceKey = generated;
    return generated;
  }

  /// Test-only: drop the in-memory device key cache.
  static void resetCacheForTesting() {
    _cachedDeviceKey = null;
  }

  static ({List<int> enc, List<int> mac}) _deriveKeys(List<int> masterKey) {
    return (
      enc: Hmac(sha256, masterKey).convert(utf8.encode('enc')).bytes,
      mac: Hmac(sha256, masterKey).convert(utf8.encode('mac')).bytes,
    );
  }

  static Uint8List _xorKeystream(
    List<int> input,
    List<int> encKey,
    List<int> iv,
  ) {
    final out = Uint8List(input.length);
    var offset = 0;
    var counter = 0;
    while (offset < input.length) {
      final block = Hmac(sha256, encKey).convert([
        ...iv,
        (counter >> 24) & 0xff,
        (counter >> 16) & 0xff,
        (counter >> 8) & 0xff,
        counter & 0xff,
      ]).bytes;
      final n = min(block.length, input.length - offset);
      for (var i = 0; i < n; i++) {
        out[offset + i] = input[offset + i] ^ block[i];
      }
      offset += n;
      counter++;
    }
    return out;
  }

  static List<int> _randomBytes(int length) {
    return List<int>.generate(length, (_) => _rng.nextInt(256));
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
