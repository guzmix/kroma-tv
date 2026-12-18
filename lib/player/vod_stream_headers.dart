import '../data/models/vod_item.dart';

/// Keeps extra HTTP headers tied to the VOD item currently being played so a
/// retry or software fallback reuses them, while a different item never
/// inherits headers from a previous external stream.
class VodExtraHeaders {
  String? _activeKey;
  Map<String, String> _headers = const {};

  static String keyFor(VodItem item) {
    final id = item.id;
    return '${id == null ? 'external' : 'iptv:$id'}|${item.streamUrl}';
  }

  Map<String, String> resolve(VodItem item, {Map<String, String>? explicit}) {
    final key = keyFor(item);
    if (explicit != null) {
      _activeKey = key;
      _headers = Map<String, String>.unmodifiable({...explicit});
    } else if (_activeKey != key) {
      _activeKey = key;
      _headers = const {};
    }
    return _headers;
  }

  void clear() {
    _activeKey = null;
    _headers = const {};
  }
}
