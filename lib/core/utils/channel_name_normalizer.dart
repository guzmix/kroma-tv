class ChannelNameNormalizer {
  static final RegExp _bracketsRegExp = RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]');
  static final RegExp _atSuffixRegExp = RegExp(r'@[a-z0-9_+-]+', caseSensitive: false);
  static final RegExp _domainSuffixRegExp = RegExp(
    r'\.(es|com|net|tv|org|uk|us|fr|de|it|pt|mx|ar|co)$',
    caseSensitive: false,
  );
  static final RegExp _qualityTokensRegExp = RegExp(
    r'\b(uhd|4k|fhd|full\s*hd|hd|sd|hevc|h265|h264|1080p|1080i|720p|576p|576i|480p|50fps|60fps|25fps|raw|vip|backup|spain|espana|esp|es|tv)\b',
    caseSensitive: false,
  );
  static final RegExp _nonAlnumRegExp = RegExp(r'[^a-z0-9]+');

  static const Map<String, String> _accentMap = {
    'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a',
    'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
    'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
    'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o',
    'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
    'ñ': 'n', 'ç': 'c',
  };

  static final RegExp _displayNoiseRegExp = RegExp(
    r'\s*\[(Geo-blocked|Not 24/7)\]',
    caseSensitive: false,
  );
  static final RegExp _displayCountryPrefixRegExp = RegExp(
    r'^(?:(?:\||\[|\()\s*(?:ES|ESP|SPAIN|US|USA|UK|FR|IT|DE|PT|LAT|MX|AR|CO)\s*(?:\||\]|\))\s*|(?:ES|ESP|SPAIN|US|USA|UK|FR|IT|DE|PT|LAT|MX|AR|CO)\s*(?:\||:|[-–—])\s*)+',
    caseSensitive: false,
  );
  static final RegExp _displayQualityBracketRegExp = RegExp(
    r'[\(\[\{]\s*(?:(?:4K|UHD|FHD|FULL\s*HD|HD|SD|HEVC|H\.?265|H\.?264|2160P?|1080[PI]?|720[PI]?|576[PI]?|480[PI]?|50FPS|60FPS|25FPS|RAW|VIP|BACKUP|HDR10?|ES|ESP|SPAIN|GEO-BLOCKED|NOT\s*24/7)\s*[/|+\-·•]?\s*)+[\)\]\}]',
    caseSensitive: false,
  );
  static final RegExp _displayQualityTokenRegExp = RegExp(
    r'\b(?:4K|UHD|FHD|FULL\s*HD|HD|SD|HEVC|H\.?265|H\.?264|2160P?|1080[PI]?|720[PI]?|576[PI]?|480[PI]?|50FPS|60FPS|25FPS|RAW|HDR10?)\b',
    caseSensitive: false,
  );
  static final RegExp _displayEdgeSeparatorsRegExp = RegExp(
    r'^[\s|:\-–—•·/]+|[\s|:\-–—•·/]+$',
  );
  static final RegExp _multiSpaceRegExp = RegExp(r'\s{2,}');
  static final RegExp _hasAlnumRegExp = RegExp(r'[A-Za-z0-9À-ÿ]');
  static final RegExp _fullHdBadgeRegExp = RegExp(r'\bFULL\s*HD\b');
  static final RegExp _hdBadgeRegExp = RegExp(r'\bHD\b');
  static final RegExp _sdBadgeRegExp = RegExp(r'\bSD\b');

  static String _foldAccentsLower(String lower) {
    var hasNonAscii = false;
    for (var i = 0; i < lower.length; i++) {
      if (lower.codeUnitAt(i) >= 128) {
        hasNonAscii = true;
        break;
      }
    }
    if (!hasNonAscii) return lower;
    final sb = StringBuffer();
    for (var i = 0; i < lower.length; i++) {
      final code = lower.codeUnitAt(i);
      if (code < 128) {
        sb.writeCharCode(code);
      } else {
        final ch = lower[i];
        sb.write(_accentMap[ch] ?? ch);
      }
    }
    return sb.toString();
  }

  /// Lowercases and strips accents while keeping spaces, for SQLite-safe search.
  /// SQLite `LOWER()` is ASCII-only, so `FÚTBOL` / `FÓRMULA 1` never match
  /// `'%fútbol%'` / `'%fórmula 1%'` unless both sides are folded first.
  static String foldForSearch(String raw) {
    if (raw.isEmpty) return '';
    return _foldAccentsLower(raw.toLowerCase());
  }

  /// Produces a compact canonical key for fuzzy channel <-> XMLTV matching.
  static String normalize(String raw) {
    if (raw.isEmpty) return '';
    var s = _foldAccentsLower(raw.toLowerCase().trim());
    s = s.replaceAll(_atSuffixRegExp, '');
    s = s.replaceAll(_bracketsRegExp, ' ');
    s = s.replaceAll(_domainSuffixRegExp, '');
    s = s.replaceAll('+', ' plus ');
    s = s.replaceAll('&', ' ');
    s = s.replaceAll(_qualityTokensRegExp, ' ');
    s = s.replaceAll(_nonAlnumRegExp, '');
    return s;
  }

  /// Strips noisy brackets like [Geo-blocked] or (1080p) for cleaner display names.
  static String cleanDisplayName(String raw) {
    if (!raw.contains('[')) return raw.trim();
    return raw.replaceAll(_displayNoiseRegExp, '').trim();
  }

  /// Strips quality, codec, and country prefix noise for channel cards that
  /// display resolution in a dedicated badge pill. Falls back safely to
  /// [cleanDisplayName] if stripping would leave an empty string.
  static String stripQualityForDisplay(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    var s = trimmed;
    s = s.replaceAll(_displayQualityBracketRegExp, ' ');
    s = s.replaceFirst(_displayCountryPrefixRegExp, '');
    s = s.replaceAll(_displayQualityTokenRegExp, ' ');
    s = s.replaceAll(_displayEdgeSeparatorsRegExp, '');
    s = s.replaceAll(_multiSpaceRegExp, ' ').trim();
    if (s.isEmpty || !_hasAlnumRegExp.hasMatch(s)) {
      final fallback = cleanDisplayName(raw);
      return fallback.isNotEmpty ? fallback : trimmed;
    }
    return s;
  }

  /// Extracts a quick pre-tune resolution tag from the M3U channel title.
  static String? extractBadgeFromName(String name) {
    final upper = name.toUpperCase();
    if (upper.contains('4K') || upper.contains('2160') || upper.contains('UHD')) {
      return '4K';
    }
    if (upper.contains('1080') ||
        upper.contains('FHD') ||
        _fullHdBadgeRegExp.hasMatch(upper)) {
      return 'FHD';
    }
    if (upper.contains('720') || _hdBadgeRegExp.hasMatch(upper)) return 'HD';
    if (upper.contains('576') || upper.contains('480') || _sdBadgeRegExp.hasMatch(upper)) {
      return 'SD';
    }
    return null;
  }
}
