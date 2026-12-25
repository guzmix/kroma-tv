import 'channel_name_normalizer.dart';

/// UTF-8 safe 3-tier matcher between M3U channels and XMLTV channel metadata.
///
/// Priority:
/// 1. Exact `tvg-id` == `<channel id>` (spaces, `+`, and accents preserved).
/// 2. Normalized `tvg-id` against `<channel id>` and every `<display-name>`.
/// 3. Normalized M3U display name (text after the `#EXTINF` comma) against
///    `<display-name>`.
class EpgChannelMatcher {
  EpgChannelMatcher._();

  static final RegExp _whitespace = RegExp(r'\s+');

  /// Case-insensitive, accent-folded, whitespace-collapsed key.
  /// Keeps `+` so `M+ Estrenos HD` stays distinct from a stripped token.
  static String normalize(String raw) {
    if (raw.isEmpty) return '';
    final folded = ChannelNameNormalizer.foldForSearch(raw.trim());
    return folded.replaceAll(_whitespace, ' ').trim();
  }

  static bool exactEquals(String? a, String? b) {
    if (a == null || b == null) return false;
    return a == b;
  }

  /// Resolves an XMLTV channel id for a playlist channel using the 3-tier order.
  static String? resolve({
    required String? tvgId,
    required String displayName,
    required Map<String, String> exactIdToChannelId,
    required Map<String, String> normalizedToChannelId,
  }) {
    final id = tvgId?.trim();
    if (id != null && id.isNotEmpty) {
      final exact = exactIdToChannelId[id];
      if (exact != null) return exact;

      final normTvg = normalize(id);
      if (normTvg.isNotEmpty) {
        final byNorm = normalizedToChannelId[normTvg];
        if (byNorm != null) return byNorm;
      }

      // Backward-compatible aggressive key used by older KromaTV EPG indexes.
      final legacy = ChannelNameNormalizer.normalize(id);
      if (legacy.isNotEmpty) {
        final byLegacy = normalizedToChannelId[legacy];
        if (byLegacy != null) return byLegacy;
      }
    }

    final normName = normalize(displayName);
    if (normName.isNotEmpty) {
      final byName = normalizedToChannelId[normName];
      if (byName != null) return byName;
    }

    final legacyName = ChannelNameNormalizer.normalize(displayName);
    if (legacyName.isNotEmpty) {
      return normalizedToChannelId[legacyName];
    }
    return null;
  }

  /// True when an XMLTV channel should be retained for the loaded playlist.
  static bool xmltvChannelMatchesPlaylist({
    required String channelId,
    required List<String> displayNames,
    required Set<String> exactTvgIds,
    required Set<String> normalizedTvgIds,
    required Set<String> normalizedDisplayNames,
    required Set<String> legacyKeys,
  }) {
    if (exactTvgIds.contains(channelId)) return true;

    final normId = normalize(channelId);
    if (normId.isNotEmpty &&
        (normalizedTvgIds.contains(normId) ||
            normalizedDisplayNames.contains(normId))) {
      return true;
    }
    final legacyId = ChannelNameNormalizer.normalize(channelId);
    if (legacyId.isNotEmpty && legacyKeys.contains(legacyId)) return true;

    for (final name in displayNames) {
      final normName = normalize(name);
      if (normName.isNotEmpty &&
          (normalizedTvgIds.contains(normName) ||
              normalizedDisplayNames.contains(normName))) {
        return true;
      }
      final legacyName = ChannelNameNormalizer.normalize(name);
      if (legacyName.isNotEmpty && legacyKeys.contains(legacyName)) {
        return true;
      }
    }
    return false;
  }
}

class EpgPlaylistChannelHint {
  final String? tvgId;
  final String displayName;

  const EpgPlaylistChannelHint({this.tvgId, required this.displayName});
}
