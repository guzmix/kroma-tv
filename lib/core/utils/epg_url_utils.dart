/// Helpers for M3U `url-tvg` / `x-tvg-url` detection and EPG download URLs.
class EpgUrlUtils {
  EpgUrlUtils._();

  static final RegExp _attrRegex = RegExp(
    r'''([a-zA-Z0-9_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s,]+))''',
  );

  static final RegExp _urlSplitRegex = RegExp(r'[,\s]+');

  /// Reads `url-tvg`, `x-tvg-url`, and `tvg-url` from an `#EXTM3U` header.
  /// Multiple URLs may be separated by commas or whitespace (M3U convention).
  static List<String> extractFromExtM3uLine(String line) {
    final detected = <String>[];
    if (!line.trimLeft().startsWith('#EXTM3U')) return detected;
    for (final match in _attrRegex.allMatches(line)) {
      final key = match.group(1)?.toLowerCase() ?? '';
      if (key != 'url-tvg' && key != 'x-tvg-url' && key != 'tvg-url') {
        continue;
      }
      final val = (match.group(2) ?? match.group(3) ?? match.group(4) ?? '')
          .trim();
      addAll(detected, splitUrls(val));
    }
    return detected;
  }

  /// Scans M3U content and returns every auto-detected EPG URL.
  static List<String> extractFromM3uContent(String content) {
    for (final raw in content.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXTM3U')) {
        return extractFromExtM3uLine(line);
      }
      if (!line.startsWith('#')) break;
    }
    return const [];
  }

  static List<String> splitUrls(String raw) {
    if (raw.trim().isEmpty) return const [];
    final urls = <String>[];
    for (final part in raw.split(_urlSplitRegex)) {
      final clean = part.trim();
      if (clean.startsWith('http://') || clean.startsWith('https://')) {
        if (!urls.contains(clean)) urls.add(clean);
      }
    }
    return urls;
  }

  static void addAll(List<String> target, Iterable<String> urls) {
    for (final url in urls) {
      if (!target.contains(url)) target.add(url);
    }
  }

  static String joinUrls(Iterable<String> urls) =>
      urls.where((u) => u.trim().isNotEmpty).join(',');

  /// Dropbox shared links must be requested with `dl=1` or `raw=1` so the
  /// response is the file bytes rather than the HTML preview page.
  static Uri prepareDownloadUri(Uri uri) {
    final host = uri.host.toLowerCase();
    final isDropbox =
        host == 'dropbox.com' ||
        host == 'www.dropbox.com' ||
        host.endsWith('.dropbox.com') ||
        host == 'dropboxusercontent.com' ||
        host.endsWith('.dropboxusercontent.com');
    if (!isDropbox) return uri;

    final params = Map<String, String>.from(uri.queryParameters);
    final dl = params['dl'];
    final raw = params['raw'];
    if (dl == '1' || raw == '1') return uri;
    params['dl'] = '1';
    return uri.replace(queryParameters: params);
  }
}
