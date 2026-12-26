import 'dart:collection';

import '../../core/constants/app_constants.dart';
import '../../core/utils/app_log.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../../core/utils/epg_channel_matcher.dart';
import '../db/app_database.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/sport_event.dart';
import '../models/vod_item.dart';
import 'media_metadata_service.dart';
import 'vod_taxonomy.dart';

typedef LiveMovieMetadataFetcher = Future<EnrichedMediaMetadata?> Function({
  required MediaContentType type,
  required String title,
  int? year,
});

/// A movie currently airing (or starting very soon) on a live IPTV channel,
/// enriched with local Xtream catalog linkage and real poster/backdrop artwork.
class LiveMovieOnTv {
  final Channel channel;
  final EpgProgram program;
  final String cleanTitle;
  final int? year;
  final VodItem? matchedVodMovie;
  final String? posterUrl;
  final String? backdropUrl;
  final double? imdbRating;
  final bool isLive;

  const LiveMovieOnTv({
    required this.channel,
    required this.program,
    required this.cleanTitle,
    this.year,
    this.matchedVodMovie,
    this.posterUrl,
    this.backdropUrl,
    this.imdbRating,
    required this.isLive,
  });

  /// Effective quality rating (0..10) prioritizing explicit Cinemeta/IMDb
  /// rating, then matched Xtream VOD IMDb rating, then composite VOD rating.
  /// Returns `null` when unknown or non-positive.
  double? get effectiveRating {
    if (imdbRating != null && imdbRating! > 0) return imdbRating;
    final vodImdb = matchedVodMovie?.imdbRating;
    if (vodImdb != null && vodImdb > 0) return vodImdb;
    final vodRating = matchedVodMovie?.rating;
    if (vodRating != null && vodRating > 0) return vodRating;
    return null;
  }

  bool get hasPoster => posterUrl != null && posterUrl!.trim().isNotEmpty;
  bool get hasBackdrop => backdropUrl != null && backdropUrl!.trim().isNotEmpty;
  bool get hasArtwork => hasBackdrop || hasPoster;

  String? get preferredLandscapeArt => hasBackdrop ? backdropUrl : posterUrl;
  String? get preferredPortraitArt => hasPoster ? posterUrl : backdropUrl;

  double progressAt(DateTime now) =>
      isLive ? program.progressAt(now) : 0.0;

  String statusLabel(DateTime now) {
    if (isLive) {
      final remMs = program.endUtcMs - now.toUtc().millisecondsSinceEpoch;
      final remMin = (remMs / 60000).ceil().clamp(1, 360);
      if (remMin >= 60) {
        final h = remMin ~/ 60;
        final m = remMin % 60;
        return m == 0 ? 'Queda ${h}h' : 'Quedan ${h}h ${m}m';
      }
      return 'Quedan $remMin min';
    }
    final local = program.startLocal;
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return 'A las $hh:$mm';
  }

  LiveMovieOnTv copyWith({
    VodItem? matchedVodMovie,
    String? posterUrl,
    String? backdropUrl,
    double? imdbRating,
  }) {
    return LiveMovieOnTv(
      channel: channel,
      program: program,
      cleanTitle: cleanTitle,
      year: year,
      matchedVodMovie: matchedVodMovie ?? this.matchedVodMovie,
      posterUrl: posterUrl ?? this.posterUrl,
      backdropUrl: backdropUrl ?? this.backdropUrl,
      imdbRating: imdbRating ?? this.imdbRating,
      isLive: isLive,
    );
  }
}

/// Priority-resolved Hero content for the unified Live-First Home tab.
sealed class HomeHeroItem {
  const HomeHeroItem();
}

final class LiveSportHeroItem extends HomeHeroItem {
  final SportEvent event;
  const LiveSportHeroItem(this.event);
}

final class LiveTvMovieHeroItem extends HomeHeroItem {
  final LiveMovieOnTv movie;
  const LiveTvMovieHeroItem(this.movie);
}

final class ContinueWatchingHeroItem extends HomeHeroItem {
  final VodItem item;
  const ContinueWatchingHeroItem(this.item);
}

final class FeaturedVodHeroItem extends HomeHeroItem {
  final VodItem movie;
  const FeaturedVodHeroItem(this.movie);
}

final class FeaturedSeriesHeroItem extends HomeHeroItem {
  final SeriesSummary series;
  const FeaturedSeriesHeroItem(this.series);
}

/// Builds a diverse, deduplicated carousel of 4–6 Hero slides (when content is
/// available) following Live-First priority:
/// 1. Live [SportEvent] with matched IPTV channel(s) (or official broadcast).
/// 2. Live TV movie ([LiveMovieOnTv]) with real backdrop/poster artwork.
/// 3. Continue Watching item.
/// 4. Featured Xtream movie with real artwork.
/// 5. Featured Xtream series with real artwork.
/// Then fills remaining slots (up to [maxSlides]) alternating across categories
/// without duplicating events, titles, or IDs.
List<HomeHeroItem> selectHomeHeroSlides({
  required List<SportEvent> sportsEvents,
  required List<LiveMovieOnTv> liveMovies,
  required List<VodItem> continueWatching,
  required List<VodItem> topMovies,
  List<SeriesSummary> topSeries = const [],
  int maxSlides = 6,
}) {
  if (maxSlides <= 0) return const [];

  final slides = <HomeHeroItem>[];
  final seenSportIds = <String>{};
  final seenTitles = <String>{};
  final seenVodIds = <int>{};

  bool addSport(SportEvent e) {
    if (slides.length >= maxSlides) return false;
    if (!seenSportIds.add(e.id)) return false;
    slides.add(LiveSportHeroItem(e));
    return true;
  }

  bool addLiveMovie(LiveMovieOnTv m) {
    if (slides.length >= maxSlides) return false;
    final norm = ChannelNameNormalizer.normalize(m.cleanTitle);
    if (norm.isNotEmpty && !seenTitles.add(norm)) return false;
    if (m.matchedVodMovie?.id != null) {
      seenVodIds.add(m.matchedVodMovie!.id!);
    }
    slides.add(LiveTvMovieHeroItem(m));
    return true;
  }

  bool addContinue(VodItem v) {
    if (slides.length >= maxSlides) return false;
    final label = v.contentType == MediaContentType.series
        ? (v.seriesName ?? v.cleanTitle)
        : v.cleanTitle;
    final norm = ChannelNameNormalizer.normalize(label);
    if (v.id != null && seenVodIds.contains(v.id)) return false;
    if (norm.isNotEmpty && !seenTitles.add(norm)) return false;
    if (v.id != null) seenVodIds.add(v.id!);
    slides.add(ContinueWatchingHeroItem(v));
    return true;
  }

  bool addFeaturedMovie(VodItem v) {
    if (slides.length >= maxSlides) return false;
    final norm = ChannelNameNormalizer.normalize(v.cleanTitle);
    if (v.id != null && seenVodIds.contains(v.id)) return false;
    if (norm.isNotEmpty && !seenTitles.add(norm)) return false;
    if (v.id != null) seenVodIds.add(v.id!);
    slides.add(FeaturedVodHeroItem(v));
    return true;
  }

  bool addFeaturedSeries(SeriesSummary s) {
    if (slides.length >= maxSlides) return false;
    final norm = ChannelNameNormalizer.normalize(s.seriesName);
    if (norm.isNotEmpty && !seenTitles.add(norm)) return false;
    slides.add(FeaturedSeriesHeroItem(s));
    return true;
  }

  // Ranked candidate pools
  final liveSportsWithChannel = sportsEvents
      .where((e) => e.isLive && e.hasChannels)
      .toList()
    ..sort((a, b) {
      final directCmp =
          (b.hasDirectEpgChannel ? 1 : 0) - (a.hasDirectEpgChannel ? 1 : 0);
      if (directCmp != 0) return directCmp;
      final matchupCmp = (b.hasMatchup ? 1 : 0) - (a.hasMatchup ? 1 : 0);
      if (matchupCmp != 0) return matchupCmp;
      return a.startTimeUtc.compareTo(b.startTimeUtc);
    });

  final liveSportsOfficialOnly = sportsEvents
      .where((e) => e.isLive && !e.hasChannels && e.hasOfficialBroadcasts)
      .toList()
    ..sort((a, b) {
      final matchupCmp = (b.hasMatchup ? 1 : 0) - (a.hasMatchup ? 1 : 0);
      if (matchupCmp != 0) return matchupCmp;
      return a.startTimeUtc.compareTo(b.startTimeUtc);
    });

  double? effectiveVodRating(VodItem v) {
    if (v.imdbRating != null && v.imdbRating! > 0) return v.imdbRating;
    if (v.rating != null && v.rating! > 0) return v.rating;
    return null;
  }

  double? effectiveSeriesRating(SeriesSummary s) {
    if (s.imdbRating != null && s.imdbRating! > 0) return s.imdbRating;
    if (s.rating != null && s.rating! > 0) return s.rating;
    return null;
  }

  final liveMoviesWithArt = liveMovies
      .where((m) => m.isLive && m.hasArtwork)
      .toList();

  final ratedHeroLiveMovies = liveMoviesWithArt
      .where(
        (m) =>
            m.effectiveRating != null &&
            m.effectiveRating! >= LiveMoviesEpgService.minHeroRating,
      )
      .toList()
    ..sort((a, b) {
      final ratingCmp = b.effectiveRating!.compareTo(a.effectiveRating!);
      if (ratingCmp != 0) return ratingCmp;
      final bdCmp = (b.hasBackdrop ? 1 : 0) - (a.hasBackdrop ? 1 : 0);
      if (bdCmp != 0) return bdCmp;
      final vodCmp = (b.matchedVodMovie != null ? 1 : 0) -
          (a.matchedVodMovie != null ? 1 : 0);
      if (vodCmp != 0) return vodCmp;
      return b.program.endUtcMs.compareTo(a.program.endUtcMs);
    });

  final unratedMatchedHeroLiveMovies = liveMoviesWithArt
      .where((m) => m.effectiveRating == null && m.matchedVodMovie != null)
      .toList()
    ..sort((a, b) {
      final bdCmp = (b.hasBackdrop ? 1 : 0) - (a.hasBackdrop ? 1 : 0);
      if (bdCmp != 0) return bdCmp;
      return b.program.endUtcMs.compareTo(a.program.endUtcMs);
    });

  final unratedArtworkOnlyHeroLiveMovies = liveMoviesWithArt
      .where((m) => m.effectiveRating == null && m.matchedVodMovie == null)
      .toList()
    ..sort((a, b) {
      final bdCmp = (b.hasBackdrop ? 1 : 0) - (a.hasBackdrop ? 1 : 0);
      if (bdCmp != 0) return bdCmp;
      return b.program.endUtcMs.compareTo(a.program.endUtcMs);
    });

  // Never put confirmed < minHeroRating movies into the Hero. When no rated
  // >= 6.5 live movie exists, allow unrated ones with Xtream match + artwork
  // as primary Cinema-on-TV slide; unrated artwork-only movies only enter if
  // the Hero would otherwise remain empty.
  final heroLiveMovies = ratedHeroLiveMovies.isNotEmpty
      ? ratedHeroLiveMovies
      : unratedMatchedHeroLiveMovies;

  final moviesWithArt = topMovies
      .where(
        (m) =>
            (m.backdropUrl?.trim().isNotEmpty ?? false) ||
            (m.posterUrl?.trim().isNotEmpty ?? false),
      )
      .toList();
  final baseMovies = moviesWithArt.isNotEmpty ? moviesWithArt : topMovies;
  final highRatedMovies = <VodItem>[];
  final unratedMovies = <VodItem>[];
  final lowRatedMovies = <VodItem>[];
  for (final m in baseMovies) {
    final r = effectiveVodRating(m);
    if (r == null) {
      unratedMovies.add(m);
    } else if (r >= LiveMoviesEpgService.minHeroRating) {
      highRatedMovies.add(m);
    } else {
      lowRatedMovies.add(m);
    }
  }
  final orderedMovies = highRatedMovies.isNotEmpty || unratedMovies.isNotEmpty
      ? <VodItem>[...highRatedMovies, ...unratedMovies]
      : const <VodItem>[];

  final seriesWithArt = topSeries
      .where(
        (s) =>
            (s.backdropUrl?.trim().isNotEmpty ?? false) ||
            (s.posterUrl?.trim().isNotEmpty ?? false),
      )
      .toList();
  final baseSeries = seriesWithArt.isNotEmpty ? seriesWithArt : topSeries;
  final highRatedSeries = <SeriesSummary>[];
  final unratedSeries = <SeriesSummary>[];
  final lowRatedSeries = <SeriesSummary>[];
  for (final s in baseSeries) {
    final r = effectiveSeriesRating(s);
    if (r == null) {
      unratedSeries.add(s);
    } else if (r >= LiveMoviesEpgService.minHeroRating) {
      highRatedSeries.add(s);
    } else {
      lowRatedSeries.add(s);
    }
  }
  final orderedSeries = highRatedSeries.isNotEmpty || unratedSeries.isNotEmpty
      ? <SeriesSummary>[...highRatedSeries, ...unratedSeries]
      : const <SeriesSummary>[];

  // Pass 1: one top item from each distinct category in strict Live-First order
  if (liveSportsWithChannel.isNotEmpty) {
    addSport(liveSportsWithChannel.first);
  }
  if (heroLiveMovies.isNotEmpty) {
    addLiveMovie(heroLiveMovies.first);
  }
  if (continueWatching.isNotEmpty) {
    addContinue(continueWatching.first);
  }
  // Allow a notable live sport with official broadcast (no local EPG) to enter
  // the carousel after the primary Live-First slots.
  if (liveSportsWithChannel.isEmpty && liveSportsOfficialOnly.isNotEmpty) {
    addSport(liveSportsOfficialOnly.first);
  }
  if (orderedMovies.isNotEmpty) {
    for (final m in orderedMovies) {
      if (addFeaturedMovie(m)) break;
    }
  }
  if (orderedSeries.isNotEmpty) {
    for (final s in orderedSeries) {
      if (addFeaturedSeries(s)) break;
    }
  }

  // Pass 2: fill remaining slots (up to maxSlides) with additional variety
  final remainingSports = <SportEvent>[
    ...liveSportsWithChannel.skip(1),
    ...liveSportsOfficialOnly,
  ];
  var spIdx = 0;
  var lmIdx = 1;
  var cwIdx = 1;
  var mvIdx = 0;
  var srIdx = 0;

  while (slides.length < maxSlides) {
    final before = slides.length;
    while (spIdx < remainingSports.length) {
      if (addSport(remainingSports[spIdx++])) break;
    }
    if (slides.length >= maxSlides) break;

    while (lmIdx < heroLiveMovies.length) {
      if (addLiveMovie(heroLiveMovies[lmIdx++])) break;
    }
    if (slides.length >= maxSlides) break;

    while (cwIdx < continueWatching.length) {
      if (addContinue(continueWatching[cwIdx++])) break;
    }
    if (slides.length >= maxSlides) break;

    while (mvIdx < orderedMovies.length) {
      if (addFeaturedMovie(orderedMovies[mvIdx++])) break;
    }
    if (slides.length >= maxSlides) break;

    while (srIdx < orderedSeries.length) {
      if (addFeaturedSeries(orderedSeries[srIdx++])) break;
    }
    if (slides.length == before) break;
  }

  // Graceful fallback when no high-rated/matched items exist yet (still
  // excluding any live TV movie confirmed below minHeroRating).
  if (slides.isEmpty) {
    if (unratedArtworkOnlyHeroLiveMovies.isNotEmpty) {
      slides.add(LiveTvMovieHeroItem(unratedArtworkOnlyHeroLiveMovies.first));
    } else if (lowRatedMovies.isNotEmpty) {
      slides.add(FeaturedVodHeroItem(lowRatedMovies.first));
    } else if (lowRatedSeries.isNotEmpty) {
      slides.add(FeaturedSeriesHeroItem(lowRatedSeries.first));
    } else {
      final anyUnratedLiveMovie = liveMovies
          .where((m) => m.isLive && m.effectiveRating == null)
          .firstOrNull;
      if (anyUnratedLiveMovie != null) {
        slides.add(LiveTvMovieHeroItem(anyUnratedLiveMovie));
      }
    }
  }

  return List<HomeHeroItem>.unmodifiable(slides);
}

/// Selects the primary Hero item using strict Live-First priority (compatibility
/// wrapper around [selectHomeHeroSlides]).
HomeHeroItem? selectHomeHero({
  required List<SportEvent> sportsEvents,
  required List<LiveMovieOnTv> liveMovies,
  required List<VodItem> continueWatching,
  required List<VodItem> topMovies,
  List<SeriesSummary> topSeries = const [],
}) {
  return selectHomeHeroSlides(
    sportsEvents: sportsEvents,
    liveMovies: liveMovies,
    continueWatching: continueWatching,
    topMovies: topMovies,
    topSeries: topSeries,
    maxSlides: 1,
  ).firstOrNull;
}

final RegExp _homeExtraChannelNoiseRegex = RegExp(
  r'\b(h\.?265|h\.?264|multi|opt|alt|bkp|back\s*up)\b',
  caseSensitive: false,
);
final RegExp _homeBackupRegex = RegExp(
  r'\b(backup|back\s*up|bkp)\b',
  caseSensitive: false,
);

/// Produces the canonical logical channel key used to deduplicate quality,
/// region, and backup variants of the same TV channel in Home.
String logicalHomeChannelKey(Channel channel) {
  final stripped = channel.name.replaceAll(_homeExtraChannelNoiseRegex, ' ');
  final normalized = ChannelNameNormalizer.normalize(stripped);
  if (normalized.isNotEmpty) return normalized;
  if (channel.normalizedName.isNotEmpty) return channel.normalizedName;
  return channel.name.toLowerCase().trim();
}

/// Builds a 0-based priority index map from the real M3U group ordering in
/// [groups], ignoring virtual groups (`Favoritos`, `Recientes`, `Todos`).
/// Lower index = higher priority in the user's IPTV playlist.
Map<String, int> buildIptvGroupPriorityMap(List<ChannelGroupSummary> groups) {
  final map = <String, int>{};
  var rank = 0;
  for (final g in groups) {
    if (g.isVirtual) continue;
    if (g.key == AppConstants.groupFavorites ||
        g.key == AppConstants.groupRecents ||
        g.key == AppConstants.groupAll) {
      continue;
    }
    final exactKey = g.key.trim();
    if (exactKey.isNotEmpty) {
      map.putIfAbsent(exactKey, () => rank);
      map.putIfAbsent(exactKey.toLowerCase(), () => rank);
    }
    final titleKey = g.title.trim().toLowerCase();
    if (titleKey.isNotEmpty) {
      map.putIfAbsent(titleKey, () => rank);
    }
    rank++;
  }
  return map;
}

int _iptvGroupRankFor(Channel ch, Map<String, int> groupPriorityMap) {
  if (groupPriorityMap.isEmpty) return 1 << 20;
  final raw = ch.groupName.trim();
  return groupPriorityMap[raw] ??
      groupPriorityMap[raw.toLowerCase()] ??
      (1 << 20);
}

int _channelQualityRank(Channel ch) {
  final badge = ChannelNameNormalizer.extractBadgeFromName(ch.name);
  var rank = switch (badge) {
    '4K' => 40,
    'FHD' => 30,
    'HD' => 20,
    'SD' => 5,
    _ => 10,
  };
  if (_homeBackupRegex.hasMatch(ch.name)) {
    rank -= 15;
  }
  return rank;
}

int _compareChannelPriority(
  Channel a,
  Channel b,
  Map<String, int> groupPriorityMap,
) {
  // 1. Earliest real IPTV group wins
  final groupCmp =
      _iptvGroupRankFor(a, groupPriorityMap)
          .compareTo(_iptvGroupRankFor(b, groupPriorityMap));
  if (groupCmp != 0) return groupCmp;

  // 2. Favorite within same group
  final favCmp = (b.isFavorite ? 1 : 0).compareTo(a.isFavorite ? 1 : 0);
  if (favCmp != 0) return favCmp;

  // 3. Video quality (4K > FHD > HD > standard > SD; penalize Backup)
  final qualCmp = _channelQualityRank(b).compareTo(_channelQualityRank(a));
  if (qualCmp != 0) return qualCmp;

  // 4. Lower channel number, then stable id
  final numCmp = a.channelNumber.compareTo(b.channelNumber);
  if (numCmp != 0) return numCmp;
  return (a.id ?? 0).compareTo(b.id ?? 0);
}

/// Picks the single highest-priority variant from [catalogChannels] for each
/// logical key in [targetKeys], ignoring every unrelated channel so scanning
/// 30k+ IPTV channels allocates O(|targetKeys|) memory instead of O(N).
Map<String, Channel> resolvePreferredHomeChannelsByKey({
  required Set<String> targetKeys,
  required List<Channel> catalogChannels,
  required Map<String, int> groupPriorityMap,
}) {
  if (targetKeys.isEmpty || catalogChannels.isEmpty) return const {};
  final bestByKey = <String, Channel>{};
  for (final ch in catalogChannels) {
    if (ch.isHidden) continue;
    final key = logicalHomeChannelKey(ch);
    if (key.isEmpty || !targetKeys.contains(key)) continue;
    final existing = bestByKey[key];
    if (existing == null ||
        _compareChannelPriority(ch, existing, groupPriorityMap) < 0) {
      bestByKey[key] = ch;
    }
  }
  return Map<String, Channel>.unmodifiable(bestByKey);
}

/// Deduplicates channels in Home so multiple variants of the same logical
/// channel (`DAZN 1 FHD`, `DAZN 1 HD`, `DAZN 1 4K`, `DAZN 1 Backup`) collapse
/// into a single tile. Preserves the recency ordering of [primaryChannels]
/// while picking the best variant from [primaryChannels] + [catalogChannels]
/// prioritizing earlier IPTV groups in [groups] (then favorite, quality, and
/// channel number). Only keys present in [primaryChannels] (capped at [limit])
/// are tracked when scanning [catalogChannels].
List<Channel> deduplicateHomeChannels({
  required List<Channel> primaryChannels,
  List<Channel> catalogChannels = const [],
  required List<ChannelGroupSummary> groups,
  int limit = 15,
}) {
  if (primaryChannels.isEmpty || limit <= 0) return const [];

  final groupPriorityMap = buildIptvGroupPriorityMap(groups);
  final orderedKeys = <String>[];
  final primaryKeys = <String>{};
  final bestByKey = <String, Channel>{};

  for (final ch in primaryChannels) {
    if (ch.isHidden) continue;
    final key = logicalHomeChannelKey(ch);
    if (key.isEmpty) continue;
    if (!primaryKeys.contains(key)) {
      if (orderedKeys.length >= limit) continue;
      primaryKeys.add(key);
      orderedKeys.add(key);
      bestByKey[key] = ch;
    } else {
      final existing = bestByKey[key];
      if (existing == null ||
          _compareChannelPriority(ch, existing, groupPriorityMap) < 0) {
        bestByKey[key] = ch;
      }
    }
  }
  if (orderedKeys.isEmpty) return const [];

  for (final ch in catalogChannels) {
    if (ch.isHidden) continue;
    final key = logicalHomeChannelKey(ch);
    if (key.isEmpty || !primaryKeys.contains(key)) continue;
    final existing = bestByKey[key];
    if (existing == null ||
        _compareChannelPriority(ch, existing, groupPriorityMap) < 0) {
      bestByKey[key] = ch;
    }
  }

  return List<Channel>.unmodifiable([
    for (final key in orderedKeys)
      if (bestByKey[key] != null) bestByKey[key]!,
  ]);
}

class _ArtworkCacheEntry {
  final String? posterUrl;
  final String? backdropUrl;
  final double? imdbRating;
  const _ArtworkCacheEntry({
    this.posterUrl,
    this.backdropUrl,
    this.imdbRating,
  });
}

/// Extracts movies currently airing (or starting soon) on live TV from EPG,
/// links them to local Xtream VOD movies when available, and lazily enriches
/// missing posters/backdrops through [MediaMetadataService] with a bounded
/// in-memory LRU cache.
class LiveMoviesEpgService {
  static const int _maxCacheEntries = 200;
  static const double minRailRating = 6.0;
  static const double minHeroRating = 6.5;

  static final RegExp _seriesEpisodePattern = RegExp(
    r'\b(?:T\d{1,2}\s*[-·:/]?\s*E\d{1,3}|S\d{1,2}\s*[-·:/]?\s*E\d{1,3}|Temp(?:orada)?\.?\s*\d+|Cap(?:[ií]tulo)?\.?\s*\d+|Episodio\s*\d+|Ep\.?\s*\d+)\b',
    caseSensitive: false,
  );
  static final RegExp _slotPrefixPattern = RegExp(
    r'^(?:cine\s+5\s+estrellas|cine\s+de\s+barrio|cine\s+en\s+casa|cine\s+cuatro|cine\s+western|noche\s+de\s+cine|el\s+pelicul[oó]n|sesi[oó]n\s+de\s+tarde|sesi[oó]n\s+continua|multicine|estreno|pel[ií]cula|cine)\s*[:\-–—]\s*',
    caseSensitive: false,
  );
  static final RegExp _yearBracketPattern = RegExp(r'[\(\[](\d{4})[\)\]]');
  static final RegExp _noiseBracketPattern = RegExp(
    r'\s*[\(\[]\s*(?:\+?\d{1,2}|tp|vose|vo|hd|fhd|uhd|4k|sd|dob|sub)\s*[\)\]]',
    caseSensitive: false,
  );
  static final RegExp _multiSpacePattern = RegExp(r'\s{2,}');
  static final RegExp _hd4kPattern =
      RegExp(r'\b(4k|uhd|fhd|1080|hd|720)\b', caseSensitive: false);

  static const List<String> _excludedCategoryTokens = [
    'sport',
    'deporte',
    'news',
    'noticia',
    'informativo',
    'magazine',
    'tertulia',
    'talk',
    'reality',
    'game',
    'concurso',
    'kids',
    'children',
    'infantil',
    'series',
    'serie',
    'sitcom',
    'soap',
    'telenovela',
    'documentary',
    'documental',
    'music',
    'musica',
    'weather',
    'tiempo',
    'shopping',
    'teletienda',
    'cooking',
    'cocina',
    'religion',
    'education',
    'educacion',
    'variedades',
    'variety',
  ];

  static const List<String> _movieCategoryTokens = [
    'movie',
    'film',
    'cine',
    'pelicula',
    'cinema',
    'drama',
    'comedy',
    'comedia',
    'thriller',
    'action',
    'accion',
    'sci-fi',
    'ciencia ficcion',
    'horror',
    'terror',
    'romance',
    'romantica',
    'western',
    'adventure',
    'aventura',
    'animation',
    'animacion',
    'fantasy',
    'fantasia',
    'crime',
    'crimen',
    'mystery',
    'misterio',
    'war',
    'belico',
    'suspense',
    'biopic',
  ];

  static const List<String> _excludedTitlePrefixes = [
    'directo',
    'telediario',
    'noticias',
    'informativo',
    'informativos',
    'el tiempo',
    'resumen',
    'previa',
    'tertulia',
    'debate',
    'concurso',
    'la ruleta',
    'pasapalabra',
    'el hormiguero',
    'espejo publico',
    'al rojo vivo',
    'la sexta noche',
    'zapeando',
    'here comes',
  ];

  final LiveMovieMetadataFetcher _metadataFetcher;
  final LinkedHashMap<String, _ArtworkCacheEntry> _artworkCache =
      LinkedHashMap<String, _ArtworkCacheEntry>();

  LiveMoviesEpgService({LiveMovieMetadataFetcher? metadataFetcher})
      : _metadataFetcher = metadataFetcher ?? _defaultMetadataFetcher;

  static Future<EnrichedMediaMetadata?> _defaultMetadataFetcher({
    required MediaContentType type,
    required String title,
    int? year,
  }) {
    return MediaMetadataService.instance.fetchMetadata(
      type: type,
      title: title,
      year: year,
      includeLetterboxd: false,
    );
  }

  /// Determines whether an EPG entry is likely a feature movie (filtering out
  /// series episodes like `T1 E3`, magazines, news, sports, and short promos).
  static bool isCandidateMovieProgram(EpgProgram program) =>
      isLikelyMovieProgram(program);

  static bool isLikelyMovieProgram(EpgProgram program) {
    final rawTitle = program.title.trim();
    if (rawTitle.length < 2) return false;

    final durationMin = program.durationMinutes;
    if (durationMin < 55 || durationMin > 260) return false;

    if (_seriesEpisodePattern.hasMatch(rawTitle)) return false;
    final desc = program.description?.trim() ?? '';
    if (desc.isNotEmpty && _seriesEpisodePattern.hasMatch(desc)) return false;

    final foldedTitle = VodTaxonomy.foldDiacritics(rawTitle);
    for (final prefix in _excludedTitlePrefixes) {
      if (foldedTitle.startsWith(prefix)) return false;
    }

    final rawCategory = program.category?.trim() ?? '';
    if (rawCategory.isNotEmpty) {
      final foldedCat = VodTaxonomy.foldDiacritics(rawCategory);
      for (final bad in _excludedCategoryTokens) {
        if (foldedCat.contains(bad)) return false;
      }
      for (final good in _movieCategoryTokens) {
        if (foldedCat.contains(good)) return true;
      }
    }

    // Fallback: explicit cinema broadcast slot prefix in the title.
    return _slotPrefixPattern.hasMatch(rawTitle);
  }

  /// Strips TV broadcast prefixes (`Cine:`, `El peliculón:`, etc.) and noise
  /// tags from an EPG movie title and extracts an optional 4-digit year.
  static ({String cleanTitle, int? year}) extractCleanMovieTitle(
    String rawTitle,
  ) {
    var working = rawTitle.trim();
    // Repeatedly strip stacked prefixes like "Cine: Estreno: Inception".
    for (var i = 0; i < 2; i++) {
      final stripped = working.replaceFirst(_slotPrefixPattern, '').trim();
      if (stripped == working || stripped.isEmpty) break;
      working = stripped;
    }

    int? year;
    final yearMatch = _yearBracketPattern.firstMatch(working);
    if (yearMatch != null) {
      final parsed = int.tryParse(yearMatch.group(1)!);
      if (parsed != null && parsed >= 1920 && parsed <= 2035) {
        year = parsed;
      }
      working = working.replaceFirst(_yearBracketPattern, ' ');
    }

    working = working
        .replaceAll(_noiseBracketPattern, ' ')
        .replaceAll(_multiSpacePattern, ' ')
        .trim();

    if (working.startsWith('"') && working.endsWith('"') && working.length > 2) {
      working = working.substring(1, working.length - 1).trim();
    }
    return (
      cleanTitle: working.isNotEmpty ? working : rawTitle.trim(),
      year: year,
    );
  }

  /// Extracts deduplicated live (and optionally imminent upcoming) movies from
  /// the user's IPTV channels and EPG maps, matching them against local Xtream
  /// VOD movies whenever available and prioritizing earlier IPTV groups.
  static List<LiveMovieOnTv> extractLiveMovies({
    required List<Channel> channels,
    required Map<String, EpgProgram> nowPlayingEpg,
    Map<String, List<EpgProgram>>? epgWindowMap,
    List<VodItem> localVodMovies = const [],
    Map<String, int> groupPriorityMap = const {},
    DateTime? nowUtc,
    int limit = 12,
  }) {
    if (channels.isEmpty ||
        (nowPlayingEpg.isEmpty && (epgWindowMap == null || epgWindowMap.isEmpty))) {
      return const [];
    }

    final now = (nowUtc ?? DateTime.now().toUtc());
    final nowMs = now.millisecondsSinceEpoch;
    final upcomingCutoffMs = nowMs + const Duration(hours: 2).inMilliseconds;

    // Index local Xtream movies by normalized title for O(1) lookup.
    final vodIndex = <String, List<VodItem>>{};
    for (final v in localVodMovies) {
      if (v.contentType != MediaContentType.movie) continue;
      final key = ChannelNameNormalizer.normalize(v.cleanTitle);
      if (key.isEmpty) continue;
      (vodIndex[key] ??= <VodItem>[]).add(v);
      if (v.normalizedTitle.isNotEmpty && v.normalizedTitle != key) {
        (vodIndex[v.normalizedTitle] ??= <VodItem>[]).add(v);
      }
    }

    final bestByMovieKey = <String, ({LiveMovieOnTv item, int score})>{};

    void consider(Channel ch, EpgProgram prog, {required bool isLive}) {
      if (!isLikelyMovieProgram(prog)) return;
      final parsed = extractCleanMovieTitle(prog.title);
      final movieKey = ChannelNameNormalizer.normalize(parsed.cleanTitle);
      if (movieKey.length < 2) return;

      final matchedVod = pickBestVodMatch(vodIndex[movieKey], parsed.year);
      final candidate = LiveMovieOnTv(
        channel: ch,
        program: prog,
        cleanTitle: parsed.cleanTitle,
        year: parsed.year ?? matchedVod?.year,
        matchedVodMovie: matchedVod,
        posterUrl: matchedVod?.posterUrl,
        backdropUrl: matchedVod?.backdropUrl,
        isLive: isLive,
      );

      final score = _channelPriorityScore(
        ch,
        isLive: isLive,
        hasVodMatch: matchedVod != null,
        groupPriorityMap: groupPriorityMap,
      );
      final existing = bestByMovieKey[movieKey];
      if (existing == null || score > existing.score) {
        bestByMovieKey[movieKey] = (item: candidate, score: score);
      }
    }

    for (final ch in channels) {
      if (ch.isHidden) continue;
      final liveProg = AppDatabase.lookupLiveProgram(ch, nowPlayingEpg);
      if (liveProg != null && liveProg.isLiveAtMs(nowMs)) {
        consider(ch, liveProg, isLive: true);
      }
      if (epgWindowMap != null && epgWindowMap.isNotEmpty) {
        final window = _lookupWindowPrograms(ch, epgWindowMap);
        for (final prog in window) {
          if (prog.isLiveAtMs(nowMs)) {
            consider(ch, prog, isLive: true);
          } else if (prog.startUtcMs > nowMs &&
              prog.startUtcMs <= upcomingCutoffMs) {
            consider(ch, prog, isLive: false);
          }
        }
      }
    }

    final list = bestByMovieKey.values.map((e) => e.item).toList();
    list.sort((a, b) {
      // Live before upcoming
      final liveCmp = (b.isLive ? 1 : 0) - (a.isLive ? 1 : 0);
      if (liveCmp != 0) return liveCmp;
      // Items with Xtream artwork first
      final artCmp = (b.hasArtwork ? 1 : 0) - (a.hasArtwork ? 1 : 0);
      if (artCmp != 0) return artCmp;
      // Favorite channels prioritized
      final favCmp = (b.channel.isFavorite ? 1 : 0) - (a.channel.isFavorite ? 1 : 0);
      if (favCmp != 0) return favCmp;
      if (a.isLive) {
        // Prefer movies with more remaining time (not ending in 2 minutes)
        return b.program.endUtcMs.compareTo(a.program.endUtcMs);
      }
      return a.program.startUtcMs.compareTo(b.program.startUtcMs);
    });

    return list.take(limit).toList(growable: false);
  }

  static List<EpgProgram> _lookupWindowPrograms(
    Channel ch,
    Map<String, List<EpgProgram>> windowMap,
  ) {
    final tvgId = ch.tvgId?.trim();
    if (tvgId != null && tvgId.isNotEmpty) {
      final exact = windowMap[tvgId];
      if (exact != null && exact.isNotEmpty) return exact;
      final lightTvg = EpgChannelMatcher.normalize(tvgId);
      final byLightTvg = windowMap['norm:$lightTvg'];
      if (byLightTvg != null && byLightTvg.isNotEmpty) return byLightTvg;
      final normTvg = ChannelNameNormalizer.normalize(tvgId);
      final byNormTvg = windowMap['norm:$normTvg'];
      if (byNormTvg != null && byNormTvg.isNotEmpty) return byNormTvg;
    }
    final lightName = EpgChannelMatcher.normalize(ch.name);
    final byLightName = windowMap['norm:$lightName'];
    if (byLightName != null && byLightName.isNotEmpty) return byLightName;
    if (ch.normalizedName.isNotEmpty) {
      final norm = windowMap['norm:${ch.normalizedName}'];
      if (norm != null && norm.isNotEmpty) return norm;
    }
    return const [];
  }

  static VodItem? pickBestVodMatch(List<VodItem>? candidates, int? year) {
    if (candidates == null || candidates.isEmpty) return null;
    VodItem? best;
    var bestScore = -1;
    for (final c in candidates) {
      var s = 0;
      if (year != null && c.year == year) s += 40;
      if (c.backdropUrl?.trim().isNotEmpty ?? false) s += 20;
      if (c.posterUrl?.trim().isNotEmpty ?? false) s += 15;
      if ((c.rating ?? 0) > 0) s += 5;
      if (s > bestScore) {
        bestScore = s;
        best = c;
      }
    }
    return best;
  }

  static int _channelPriorityScore(
    Channel ch, {
    required bool isLive,
    required bool hasVodMatch,
    Map<String, int> groupPriorityMap = const {},
  }) {
    var score = 0;
    if (isLive) score += 10000;
    if (groupPriorityMap.isNotEmpty) {
      final gRank = _iptvGroupRankFor(ch, groupPriorityMap);
      if (gRank < (1 << 20)) {
        // Earlier IPTV groups take precedence over later groups.
        score += (5000 - (gRank * 20)).clamp(200, 5000);
      }
    }
    if (hasVodMatch) score += 40;
    if (ch.isFavorite) score += 100;
    if (_hd4kPattern.hasMatch(ch.name)) {
      final lower = ch.name.toLowerCase();
      if (lower.contains('4k') || lower.contains('uhd')) {
        score += 24;
      } else if (lower.contains('fhd') || lower.contains('1080')) {
        score += 18;
      } else {
        score += 12;
      }
    }
    if (_homeBackupRegex.hasMatch(ch.name)) {
      score -= 15;
    }
    if (ch.logoUrl?.trim().isNotEmpty ?? false) score += 6;
    return score;
  }

  /// Curates live TV movies for Home's rail:
  /// - Always discards items with a known rating below [minRating].
  /// - Ranks rated items (`>= minRating`) first by: live -> rating desc ->
  ///   artwork -> favorite channel -> remaining time desc.
  /// - Fills any remaining slots up to [limit] only with unrated candidates
  ///   that have real artwork or a local Xtream match (unless
  ///   [requireArtworkForUnrated] is false during pre-enrichment initial seed).
  static List<LiveMovieOnTv> curateLiveMovies(
    List<LiveMovieOnTv> items, {
    required int limit,
    double minRating = minRailRating,
    bool requireArtworkForUnrated = true,
  }) {
    if (items.isEmpty || limit <= 0) return const [];

    final rated = <LiveMovieOnTv>[];
    final unratedFallback = <LiveMovieOnTv>[];

    for (final item in items) {
      final rating = item.effectiveRating;
      if (rating != null) {
        if (rating < minRating) continue;
        rated.add(item);
      } else if (!requireArtworkForUnrated ||
          item.hasArtwork ||
          item.matchedVodMovie != null) {
        unratedFallback.add(item);
      }
    }

    int compareTail(LiveMovieOnTv a, LiveMovieOnTv b) {
      final artCmp = (b.hasArtwork ? 1 : 0) - (a.hasArtwork ? 1 : 0);
      if (artCmp != 0) return artCmp;
      final favCmp =
          (b.channel.isFavorite ? 1 : 0) - (a.channel.isFavorite ? 1 : 0);
      if (favCmp != 0) return favCmp;
      if (a.isLive) {
        return b.program.endUtcMs.compareTo(a.program.endUtcMs);
      }
      return a.program.startUtcMs.compareTo(b.program.startUtcMs);
    }

    rated.sort((a, b) {
      final liveCmp = (b.isLive ? 1 : 0) - (a.isLive ? 1 : 0);
      if (liveCmp != 0) return liveCmp;
      final ratingCmp = b.effectiveRating!.compareTo(a.effectiveRating!);
      if (ratingCmp != 0) return ratingCmp;
      return compareTail(a, b);
    });

    unratedFallback.sort((a, b) {
      final liveCmp = (b.isLive ? 1 : 0) - (a.isLive ? 1 : 0);
      if (liveCmp != 0) return liveCmp;
      return compareTail(a, b);
    });

    if (rated.length >= limit) {
      return List<LiveMovieOnTv>.unmodifiable(rated.take(limit));
    }
    return List<LiveMovieOnTv>.unmodifiable([
      ...rated,
      ...unratedFallback.take(limit - rated.length),
    ]);
  }

  /// Lazily resolves missing posters/backdrops (and IMDb ratings at zero extra
  /// cost) for up to [maxEnrichCount] live movies using an in-memory LRU cache.
  Future<List<LiveMovieOnTv>> enrichMissingArtwork(
    List<LiveMovieOnTv> items, {
    int maxEnrichCount = 12,
    Duration delayBetweenLookups = Duration.zero,
  }) async {
    if (items.isEmpty) return items;
    final result = List<LiveMovieOnTv>.of(items);
    var lookups = 0;

    for (var i = 0; i < result.length; i++) {
      final item = result[i];
      if (item.hasArtwork) continue;

      final key =
          '${ChannelNameNormalizer.normalize(item.cleanTitle)}|${item.year ?? ""}';
      if (_artworkCache.containsKey(key)) {
        final cached = _artworkCache.remove(key)!;
        _artworkCache[key] = cached;
        if (cached.posterUrl != null ||
            cached.backdropUrl != null ||
            cached.imdbRating != null) {
          result[i] = item.copyWith(
            posterUrl: cached.posterUrl ?? item.posterUrl,
            backdropUrl: cached.backdropUrl ?? item.backdropUrl,
            imdbRating: cached.imdbRating ?? item.imdbRating,
          );
        }
        continue;
      }

      if (lookups >= maxEnrichCount) continue;
      if (lookups > 0 && delayBetweenLookups > Duration.zero) {
        await Future<void>.delayed(delayBetweenLookups);
      }
      lookups++;

      try {
        final meta = await _metadataFetcher(
          type: MediaContentType.movie,
          title: item.cleanTitle,
          year: item.year,
        );
        final rating = (meta?.imdbRating != null && meta!.imdbRating! > 0)
            ? meta.imdbRating
            : ((meta?.compositeRating != null && meta!.compositeRating! > 0)
                ? meta.compositeRating
                : null);
        final entry = _ArtworkCacheEntry(
          posterUrl: meta?.posterUrl?.trim().isNotEmpty == true
              ? meta!.posterUrl!.trim()
              : null,
          backdropUrl: meta?.backdropUrl?.trim().isNotEmpty == true
              ? meta!.backdropUrl!.trim()
              : null,
          imdbRating: rating,
        );
        _putCache(key, entry);
        if (entry.posterUrl != null ||
            entry.backdropUrl != null ||
            entry.imdbRating != null) {
          result[i] = item.copyWith(
            posterUrl: entry.posterUrl ?? item.posterUrl,
            backdropUrl: entry.backdropUrl ?? item.backdropUrl,
            imdbRating: entry.imdbRating ?? item.imdbRating,
          );
        }
      } catch (e, st) {
        AppLog.swallowed(
          'lib/data/services/live_movies_epg_service.dart: artwork lookup failed',
          e,
          st,
        );
      }
    }
    return List<LiveMovieOnTv>.unmodifiable(result);
  }

  void _putCache(String key, _ArtworkCacheEntry entry) {
    _artworkCache.remove(key);
    _artworkCache[key] = entry;
    while (_artworkCache.length > _maxCacheEntries) {
      _artworkCache.remove(_artworkCache.keys.first);
    }
  }

  void clearCacheForTesting() => _artworkCache.clear();
}
