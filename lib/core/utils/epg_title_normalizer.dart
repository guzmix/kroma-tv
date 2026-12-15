class EpgTitleNormalizer {
  static final RegExp _episodeCode = RegExp(
    r'\bT\s*(\d+)\s*EP\.?\s*(\d+)\b',
    caseSensitive: false,
  );
  static final RegExp _duplicateCode = RegExp(
    r'\s+(?:T\s*(\d+)\s*)?E\s*(\d+)\s*$',
    caseSensitive: false,
  );

  static String normalize(String title) {
    var normalized = title.trim();
    final episode = _episodeCode.firstMatch(normalized);
    if (episode == null) return normalized;

    final season = int.tryParse(episode.group(1) ?? '');
    final episodeNumber = int.tryParse(episode.group(2) ?? '');
    if (season == null || episodeNumber == null) return normalized;

    while (true) {
      final duplicate = _duplicateCode.firstMatch(normalized);
      if (duplicate == null) break;

      final duplicateSeason = int.tryParse(duplicate.group(1) ?? '');
      final duplicateEpisode = int.tryParse(duplicate.group(2) ?? '');
      if ((duplicateSeason != null && duplicateSeason != season) ||
          duplicateEpisode != episodeNumber) {
        break;
      }

      normalized = normalized.substring(0, duplicate.start).trimRight();
    }

    return normalized;
  }
}
