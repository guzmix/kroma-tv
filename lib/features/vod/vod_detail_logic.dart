import '../../core/utils/channel_name_normalizer.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/media_metadata_service.dart';

/// Pure helpers for the cinematic movie & series detail views.
class VodDetailLogic {
  static const String antiSpoilerPrefKey = 'kroma_vod_anti_spoiler';

  static final RegExp _imdbId = RegExp(r'^tt\d+$');
  static final RegExp _codecHevc = RegExp(
    r'\b(hevc|h\.?265|x265)\b',
    caseSensitive: false,
  );
  static final RegExp _codecAvc = RegExp(
    r'\b(h\.?264|x264|avc)\b',
    caseSensitive: false,
  );
  static final RegExp _audioHint = RegExp(
    r'\b(atmos|truehd|dts(?:-hd)?|eac3|ac3|aac|5\.1|7\.1)\b',
    caseSensitive: false,
  );
  static final RegExp _epPrefixCode = RegExp(
    r'^(?:S\d{1,2}\s*[·\-.]?\s*E\d{1,3}|T\d{1,2}\s*[·\-.]?\s*E\d{1,3}|\d{1,2}x\d{1,3}|(?:Ep(?:isod(?:io|e))?|Cap(?:[ií]tulo)?)\.?\s*\d{1,3})(?:\s*[-–—:|·•]\s*|\s+|$)',
    caseSensitive: false,
  );
  static final RegExp _epLeadingSep = RegExp(r'^[\s\-–—:|·•]+');
  static final RegExp _epTrailingSep = RegExp(r'[\s\-–—:|·•]+$');
  static final RegExp _hmsDurationRe = RegExp(r'^(\d{1,2}):(\d{2}):(\d{2})$');
  static final RegExp _hoursMinsDurationRe = RegExp(
    r'^(\d+)\s*h(?:r|rs|our|ours|ora|oras)?(?:\s*(\d+)\s*m(?:in|ins|inutos?)?)?$',
    caseSensitive: false,
  );
  static final RegExp _minsOnlyDurationRe = RegExp(
    r'^(\d+)\s*(?:m|min|mins|minuto|minutos)?$',
    caseSensitive: false,
  );
  static final RegExp _zeroDurationRe = RegExp(
    r'^(?:0+|0{1,2}:0{2}(?::0{2})?|0+\s*(?:h|hr|hrs|m|min|mins|s|sec|seg))$',
    caseSensitive: false,
  );
  static final RegExp _genreSepRe = RegExp(r'[,·/|;•]+');
  static final RegExp _multiSpaceRe = RegExp(r'\s+');

  static String moviePrimaryCta(VodItem movie) =>
      movie.hasResume ? 'Continuar' : 'Reproducir';

  static String seriesPrimaryCta(
    VodItem? episode, {
    required bool hasWatchProgress,
  }) {
    if (episode == null) return 'Reproducir';
    if (episode.hasResume || (hasWatchProgress && !episode.isWatched)) {
      return 'Continuar ${episode.episodeCode}';
    }
    return 'Reproducir';
  }

  static bool seriesHasWatchProgress(List<VodItem> episodes) =>
      episodes.any((e) => e.hasResume || e.isWatched);

  static List<int> seasonsOf(List<VodItem> episodes) {
    final seasons = episodes.map((e) => e.effectiveSeasonNumber).toSet().toList()
      ..sort();
    return seasons;
  }

  static List<VodItem> episodesForSeason(
    List<VodItem> episodes,
    int season, {
    bool alreadySorted = false,
  }) {
    final matching = episodes
        .where((e) => e.effectiveSeasonNumber == season)
        .toList();
    if (alreadySorted || matching.length <= 1) return matching;
    return VodSeriesProgressHelper.sortEpisodes(matching);
  }

  static int indexOfEpisode(List<VodItem> episodes, VodItem? target) {
    if (target == null || episodes.isEmpty) return 0;
    if (target.id != null) {
      final byId = episodes.indexWhere((e) => e.id == target.id);
      if (byId >= 0) return byId;
    }
    final byUrl = episodes.indexWhere((e) => e.streamUrl == target.streamUrl);
    if (byUrl >= 0) return byUrl;
    final targetId = target.resolvedEpisodeIdentity;
    final byIdentity = episodes.indexWhere(
      (e) => e.resolvedEpisodeIdentity == targetId,
    );
    return byIdentity >= 0 ? byIdentity : 0;
  }

  static bool hideEpisodeSpoilers(VodItem episode, bool antiSpoiler) =>
      antiSpoiler && !episode.isWatched;

  /// Strips redundant series name and episode-code prefixes (e.g.
  /// `Ragnarok - S01E01 - El chico nuevo`, `S01E01 - El chico nuevo`,
  /// `1x01 · El chico nuevo`) so episode cards show the clean episode name.
  static String cleanEpisodeTitle(VodItem ep) {
    final series = (ep.seriesName ?? '').trim();
    final foldedSeries = ChannelNameNormalizer.foldForSearch(series);

    String strip(String input) {
      var s = input.trim();
      if (s.isEmpty) return '';
      if (series.isNotEmpty && s.length >= series.length) {
        final head = ChannelNameNormalizer.foldForSearch(
          s.substring(0, series.length),
        );
        if (head == foldedSeries) {
          final rest = s.substring(series.length);
          if (rest.isEmpty ||
              RegExp(r'^[\s\-–—:|·•]').hasMatch(rest)) {
            s = rest.replaceFirst(_epLeadingSep, '');
          }
        }
      }
      for (var i = 0; i < 2; i++) {
        final next = s.replaceFirst(_epPrefixCode, '');
        if (next == s) break;
        s = next.replaceFirst(_epLeadingSep, '');
      }
      s = s.replaceFirst(_epLeadingSep, '').replaceFirst(_epTrailingSep, '').trim();
      return s;
    }

    final cleanedTitle = strip(ep.title);
    if (cleanedTitle.isNotEmpty &&
        ChannelNameNormalizer.foldForSearch(cleanedTitle) != foldedSeries) {
      return cleanedTitle;
    }

    final cleanField = strip(ep.cleanTitle);
    if (cleanField.isNotEmpty &&
        ChannelNameNormalizer.foldForSearch(cleanField) != foldedSeries) {
      return cleanField;
    }

    final fallback = ep.effectiveEpisodeNumber > 0
        ? 'Episodio ${ep.effectiveEpisodeNumber}'
        : '';
    if (fallback.isNotEmpty) return fallback;
    if (ep.cleanTitle.trim().isNotEmpty) return ep.cleanTitle.trim();
    return ep.title.trim();
  }

  /// Compact episode duration label (`48 min`), or `null` when unknown / zero.
  static String? episodeDurationLabel(VodItem ep) {
    if (ep.durationSec > 0) {
      final mins = (ep.durationSec / 60).round();
      if (mins > 0) return '$mins min';
    }
    final rt = ep.runtime?.trim() ?? '';
    if (rt.isEmpty || rt == '0' || rt.toLowerCase() == '0 min') return null;
    return rt;
  }

  static String? titleLogoUrl(String? imdbId) {
    final id = (imdbId ?? '').trim();
    if (!_imdbId.hasMatch(id)) return null;
    return 'https://images.metahub.space/logo/medium/$id/img';
  }

  static bool isValidImdbId(String? imdbId) =>
      _imdbId.hasMatch((imdbId ?? '').trim());

  static String formatClock(int sec) {
    final d = Duration(seconds: sec < 0 ? 0 : sec);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  static String? qualityBadge(String title) =>
      ChannelNameNormalizer.extractBadgeFromName(title);

  static String? codecBadge(String title) {
    if (_codecHevc.hasMatch(title)) return 'HEVC';
    if (_codecAvc.hasMatch(title)) return 'H.264';
    return null;
  }

  static String? audioBadge(String title) {
    final match = _audioHint.firstMatch(title);
    if (match == null) return null;
    return match.group(0)!.toUpperCase();
  }

  static String? containerBadge(String streamUrl) {
    final path = streamUrl.split('?').first.toLowerCase();
    for (final ext in const ['mkv', 'mp4', 'avi', 'm3u8', 'ts', 'mov']) {
      if (path.endsWith('.$ext')) return ext.toUpperCase();
    }
    return null;
  }

  static String _formatMinutesHuman(int totalMinutes) {
    final h = totalMinutes ~/ 60;
    final m = totalMinutes % 60;
    if (h > 0 && m > 0) return '$h h $m min';
    if (h > 0) return '$h h';
    return '$m min';
  }

  /// Formats raw runtime strings (`"02:30:00"`, `"01:05:12"`, `"155 min"`,
  /// `"155"`, `"2h 15m"`) or [durationSec] into natural human duration text
  /// (`"2 h 30 min"`, `"1 h 5 min"`, `"45 min"`, `"2 h"`).
  static String? formatHumanDuration({String? runtime, int durationSec = 0}) {
    final raw = (runtime ?? '').replaceAll(_multiSpaceRe, ' ').trim();
    if (raw.isNotEmpty) {
      final hms = _hmsDurationRe.firstMatch(raw);
      if (hms != null) {
        final h = int.parse(hms.group(1)!);
        final m = int.parse(hms.group(2)!);
        final s = int.parse(hms.group(3)!);
        final totalMins = h * 60 + m + (s >= 30 ? 1 : 0);
        if (totalMins > 0) return _formatMinutesHuman(totalMins);
      } else {
        final hm = _hoursMinsDurationRe.firstMatch(raw);
        if (hm != null) {
          final h = int.parse(hm.group(1)!);
          final m = int.tryParse(hm.group(2) ?? '') ?? 0;
          final totalMins = h * 60 + m;
          if (totalMins > 0) return _formatMinutesHuman(totalMins);
        } else {
          final minsMatch = _minsOnlyDurationRe.firstMatch(raw);
          if (minsMatch != null) {
            final mins = int.parse(minsMatch.group(1)!);
            if (mins > 0) return _formatMinutesHuman(mins);
          } else if (!_zeroDurationRe.hasMatch(raw)) {
            return raw;
          }
        }
      }
    }

    if (durationSec > 0) {
      final totalMins = (durationSec / 60).round();
      if (totalMins > 0) return _formatMinutesHuman(totalMins);
    }

    return null;
  }

  static String? _formatGenresLine(String? rawGenres, String canonicalGenre) {
    final localized = MediaMetadataService.localizeGenresToSpanish(rawGenres);
    final raw = (localized ?? '').trim();
    if (raw.isNotEmpty) {
      final seen = <String>{};
      final parts = <String>[];
      for (final piece in raw.split(_genreSepRe)) {
        final clean = piece.replaceAll(_multiSpaceRe, ' ').trim();
        if (clean.isEmpty) continue;
        if (seen.add(clean.toLowerCase())) {
          parts.add(clean);
        }
      }
      if (parts.isNotEmpty) return parts.join(', ');
    }
    final canonical = canonicalGenre.trim();
    if (canonical.isNotEmpty && canonical != 'Otros') {
      return canonical;
    }
    return null;
  }

  static String? movieGenresLine(VodItem movie) =>
      _formatGenresLine(movie.genres, movie.canonicalGenre);

  static String? seriesGenresLine(SeriesSummary series) =>
      _formatGenresLine(series.genres, series.canonicalGenre);

  static List<String> movieMetaItems(VodItem movie) {
    final badge = qualityBadge(movie.title);
    final duration = formatHumanDuration(
      runtime: movie.runtime,
      durationSec: movie.durationSec,
    );
    return <String>[
      if (movie.year != null) '${movie.year}',
      ?duration,
      ?badge,
      if (movie.platform != 'Otros') movie.platform,
    ];
  }

  static List<String> seriesMetaItems(
    SeriesSummary series, {
    required int seasonCount,
    required int episodeCount,
    bool includeRating = true,
  }) {
    final seasons = seasonCount > 0 ? seasonCount : series.seasonCount;
    final episodes = episodeCount > 0 ? episodeCount : series.episodeCount;
    return <String>[
      if (series.year != null) '${series.year}',
      if (seasons > 0)
        '$seasons ${seasons == 1 ? 'temporada' : 'temporadas'}',
      if (episodes > 0) '$episodes ep.',
      if (includeRating && series.rating != null && series.rating! > 0)
        series.rating!.toStringAsFixed(1),
      if (series.platform != 'Otros') series.platform,
    ];
  }

  static List<String> technicalFooter({
    required String title,
    required String streamUrl,
    String? runtime,
    int durationSec = 0,
    String? platform,
    String? imdbId,
  }) {
    final quality = qualityBadge(title);
    final codec = codecBadge(title);
    final audio = audioBadge(title);
    final container = containerBadge(streamUrl);
    final duration = formatHumanDuration(
      runtime: runtime,
      durationSec: durationSec,
    );
    return <String>[
      ?quality,
      ?codec,
      ?audio,
      ?container,
      ?duration,
      if (platform != null && platform != 'Otros') platform,
      if (isValidImdbId(imdbId)) imdbId!.trim(),
    ];
  }

  static List<VodItem> similarMovies(
    List<VodItem> candidates, {
    required VodItem current,
    int limit = 12,
  }) {
    return candidates
        .where((m) => m.id != current.id && m.cleanTitle != current.cleanTitle)
        .take(limit)
        .toList();
  }

  static List<SeriesSummary> similarSeries(
    List<SeriesSummary> candidates, {
    required SeriesSummary current,
    int limit = 12,
  }) {
    return candidates
        .where((s) => s.seriesName != current.seriesName)
        .take(limit)
        .toList();
  }
}
