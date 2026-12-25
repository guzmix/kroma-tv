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
  static ({List<int> enc, List<int> mac})? _cachedDeviceSubkeys;
  static final Map<String, ({List<int> enc, List<int> mac})>
      _cachedCloudSubkeys = {};
  static final Map<String, List<int>> _cachedCloudMasterKeys = {};
  static final List<int> _pepperBytes = utf8.encode(_cloudPepper);
  static final List<int> _encLabelBytes = utf8.encode('enc');
  static final List<int> _macLabelBytes = utf8.encode('mac');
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
    await deviceKey();
    final keys = _cachedDeviceSubkeys ??= _deriveKeys(_cachedDeviceKey!);
    return _encryptWithSubkeys(plaintext, keys);
  }

  static Future<String> decrypt(String stored) async {
    if (!isEncrypted(stored)) return stored;
    await deviceKey();
    final keys = _cachedDeviceSubkeys ??= _deriveKeys(_cachedDeviceKey!);
    return _decryptWithSubkeys(stored, keys);
  }

  static String encryptForCloud(String plaintext, String userId) {
    if (plaintext.isEmpty || isEncrypted(plaintext)) return plaintext;
    return _encryptWithSubkeys(plaintext, _cloudSubkeysForUser(userId));
  }

  static String decryptForCloud(String stored, String userId) {
    if (stored.isEmpty || !isEncrypted(stored)) return stored;
    return _decryptWithSubkeys(stored, _cloudSubkeysForUser(userId));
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
    final trimmed = userId.trim();
    final cached = _cachedCloudMasterKeys[trimmed];
    if (cached != null) return cached;
    if (_cachedCloudMasterKeys.length >= 16) {
      _cachedCloudMasterKeys.clear();
      _cachedCloudSubkeys.clear();
    }
    final key = Hmac(sha256, _pepperBytes).convert(utf8.encode(trimmed)).bytes;
    _cachedCloudMasterKeys[trimmed] = key;
    return key;
  }

  static ({List<int> enc, List<int> mac}) _cloudSubkeysForUser(String userId) {
    final trimmed = userId.trim();
    final cached = _cachedCloudSubkeys[trimmed];
    if (cached != null) return cached;
    final subkeys = _deriveKeys(cloudKeyForUser(trimmed));
    _cachedCloudSubkeys[trimmed] = subkeys;
    return subkeys;
  }

  static String encryptWithKey(String plaintext, List<int> masterKey) {
    return _encryptWithSubkeys(plaintext, _deriveKeys(masterKey));
  }

  static String decryptWithKey(String stored, List<int> masterKey) {
    if (!isEncrypted(stored)) return stored;
    return _decryptWithSubkeys(stored, _deriveKeys(masterKey));
  }

  static String _encryptWithSubkeys(
    String plaintext,
    ({List<int> enc, List<int> mac}) keys,
  ) {
    final iv = _randomBytes(16);
    final plainBytes = utf8.encode(plaintext);
    final cipher = _xorKeystream(plainBytes, keys.enc, iv);
    final macInput = Uint8List(16 + cipher.length);
    macInput.setRange(0, 16, iv);
    macInput.setRange(16, macInput.length, cipher);
    final mac = Hmac(sha256, keys.mac).convert(macInput).bytes;
    final payload = Uint8List(48 + cipher.length);
    payload.setRange(0, 16, iv);
    payload.setRange(16, 48, mac);
    payload.setRange(48, payload.length, cipher);
    return '$prefix${base64Url.encode(payload)}';
  }

  static String _decryptWithSubkeys(
    String stored,
    ({List<int> enc, List<int> mac}) keys,
  ) {
    if (!isEncrypted(stored)) return stored;
    final raw = base64Url.decode(stored.substring(prefix.length));
    if (raw.length < 16 + 32) {
      throw const FormatException('Invalid SecretBox payload');
    }
    final iv = Uint8List.sublistView(raw, 0, 16);
    final mac = Uint8List.sublistView(raw, 16, 48);
    final cipher = Uint8List.sublistView(raw, 48);
    final macInput = Uint8List(16 + cipher.length);
    macInput.setRange(0, 16, iv);
    macInput.setRange(16, macInput.length, cipher);
    final expected = Hmac(sha256, keys.mac).convert(macInput).bytes;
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
      _cachedDeviceSubkeys = null;
      return _cachedDeviceKey!;
    }
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_prefKey);
    if (existing != null && existing.isNotEmpty) {
      _cachedDeviceKey = base64Url.decode(existing);
      _cachedDeviceSubkeys = null;
      return _cachedDeviceKey!;
    }
    final generated = _randomBytes(32);
    await prefs.setString(_prefKey, base64Url.encode(generated));
    _cachedDeviceKey = generated;
    _cachedDeviceSubkeys = null;
    return generated;
  }

  /// Test-only: drop the in-memory device key cache.
  static void resetCacheForTesting() {
    _cachedDeviceKey = null;
    _cachedDeviceSubkeys = null;
    _cachedCloudMasterKeys.clear();
    _cachedCloudSubkeys.clear();
  }

  static ({List<int> enc, List<int> mac}) _deriveKeys(List<int> masterKey) {
    final hmac = Hmac(sha256, masterKey);
    return (
      enc: hmac.convert(_encLabelBytes).bytes,
      mac: hmac.convert(_macLabelBytes).bytes,
    );
  }

  static Uint8List _xorKeystream(
    List<int> input,
    List<int> encKey,
    List<int> iv,
  ) {
    final out = Uint8List(input.length);
    final hmac = Hmac(sha256, encKey);
    final counterBuf = Uint8List(20);
    counterBuf.setRange(0, 16, iv);
    var offset = 0;
    var counter = 0;
    while (offset < input.length) {
      counterBuf[16] = (counter >> 24) & 0xff;
      counterBuf[17] = (counter >> 16) & 0xff;
      counterBuf[18] = (counter >> 8) & 0xff;
      counterBuf[19] = counter & 0xff;
      final block = hmac.convert(counterBuf).bytes;
      final n = min(block.length, input.length - offset);
      for (var i = 0; i < n; i++) {
        out[offset + i] = input[offset + i] ^ block[i];
      }
      offset += n;
      counter++;
    }
    return out;
  }

  static Uint8List _randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _rng.nextInt(256);
    }
    return out;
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
