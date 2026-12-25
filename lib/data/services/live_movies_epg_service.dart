import 'dart:collection';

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
  final bool isLive;

  const LiveMovieOnTv({
    required this.channel,
    required this.program,
    required this.cleanTitle,
    this.year,
    this.matchedVodMovie,
    this.posterUrl,
    this.backdropUrl,
    required this.isLive,
  });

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
  }) {
    return LiveMovieOnTv(
      channel: channel,
      program: program,
      cleanTitle: cleanTitle,
      year: year,
      matchedVodMovie: matchedVodMovie ?? this.matchedVodMovie,
      posterUrl: posterUrl ?? this.posterUrl,
      backdropUrl: backdropUrl ?? this.backdropUrl,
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

/// Selects the most relevant Hero item using strict Live-First priority:
/// 1. Live [SportEvent] with matched IPTV channel(s).
/// 2. Live TV movie ([LiveMovieOnTv]) with real backdrop/poster artwork.
/// 3. Latest Continue Watching item or featured Xtream movie (falling back
///    to any live TV movie if the VOD catalog is empty).
HomeHeroItem? selectHomeHero({
  required List<SportEvent> sportsEvents,
  required List<LiveMovieOnTv> liveMovies,
  required List<VodItem> continueWatching,
  required List<VodItem> topMovies,
}) {
  // Priority 1: Live sport with IPTV channel(s)
  final liveSportsWithChannel = sportsEvents
      .where((e) => e.isLive && e.hasChannels)
      .toList(growable: false);
  if (liveSportsWithChannel.isNotEmpty) {
    liveSportsWithChannel.sort((a, b) {
      final directCmp =
          (b.hasDirectEpgChannel ? 1 : 0) - (a.hasDirectEpgChannel ? 1 : 0);
      if (directCmp != 0) return directCmp;
      final matchupCmp = (b.hasMatchup ? 1 : 0) - (a.hasMatchup ? 1 : 0);
      if (matchupCmp != 0) return matchupCmp;
      return a.startTimeUtc.compareTo(b.startTimeUtc);
    });
    return LiveSportHeroItem(liveSportsWithChannel.first);
  }

  // Priority 2: Live movie on TV with real artwork (backdrop preferred)
  final liveMoviesWithArt = liveMovies
      .where((m) => m.isLive && m.hasArtwork)
      .toList(growable: false);
  if (liveMoviesWithArt.isNotEmpty) {
    liveMoviesWithArt.sort((a, b) {
      final bdCmp = (b.hasBackdrop ? 1 : 0) - (a.hasBackdrop ? 1 : 0);
      if (bdCmp != 0) return bdCmp;
      final vodCmp = (b.matchedVodMovie != null ? 1 : 0) -
          (a.matchedVodMovie != null ? 1 : 0);
      if (vodCmp != 0) return vodCmp;
      return b.program.endUtcMs.compareTo(a.program.endUtcMs);
    });
    return LiveTvMovieHeroItem(liveMoviesWithArt.first);
  }

  // Priority 3: Latest Continue Watching item or featured Xtream movie
  if (continueWatching.isNotEmpty) {
    return ContinueWatchingHeroItem(continueWatching.first);
  }
  if (topMovies.isNotEmpty) {
    final withArt = topMovies.where(
      (m) =>
          (m.backdropUrl?.trim().isNotEmpty ?? false) ||
          (m.posterUrl?.trim().isNotEmpty ?? false),
    );
    return FeaturedVodHeroItem(withArt.isNotEmpty ? withArt.first : topMovies.first);
  }

  // Graceful fallback if VOD catalog is empty
  final anyLiveMovie = liveMovies.where((m) => m.isLive).firstOrNull;
  if (anyLiveMovie != null) {
    return LiveTvMovieHeroItem(anyLiveMovie);
  }
  return null;
}

class _ArtworkCacheEntry {
  final String? posterUrl;
  final String? backdropUrl;
  const _ArtworkCacheEntry({this.posterUrl, this.backdropUrl});
}

/// Extracts movies currently airing (or starting soon) on live TV from EPG,
/// links them to local Xtream VOD movies when available, and lazily enriches
/// missing posters/backdrops through [MediaMetadataService] with a bounded
/// in-memory LRU cache.
class LiveMoviesEpgService {
  static const int _maxCacheEntries = 200;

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
  /// VOD movies whenever available.
  static List<LiveMovieOnTv> extractLiveMovies({
    required List<Channel> channels,
    required Map<String, EpgProgram> nowPlayingEpg,
    Map<String, List<EpgProgram>>? epgWindowMap,
    List<VodItem> localVodMovies = const [],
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

      final matchedVod = _pickBestVodMatch(vodIndex[movieKey], parsed.year);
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

  static VodItem? _pickBestVodMatch(List<VodItem>? candidates, int? year) {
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
  }) {
    var score = 0;
    if (isLive) score += 200;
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
    if (ch.logoUrl?.trim().isNotEmpty ?? false) score += 6;
    return score;
  }

  /// Lazily resolves missing posters/backdrops for up to [maxEnrichCount] live
  /// movies using an in-memory LRU cache so repeated home visits avoid
  /// redundant network calls.
  Future<List<LiveMovieOnTv>> enrichMissingArtwork(
    List<LiveMovieOnTv> items, {
    int maxEnrichCount = 12,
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
        if (cached.posterUrl != null || cached.backdropUrl != null) {
          result[i] = item.copyWith(
            posterUrl: cached.posterUrl,
            backdropUrl: cached.backdropUrl,
          );
        }
        continue;
      }

      if (lookups >= maxEnrichCount) continue;
      lookups++;

      try {
        final meta = await _metadataFetcher(
          type: MediaContentType.movie,
          title: item.cleanTitle,
          year: item.year,
        );
        final entry = _ArtworkCacheEntry(
          posterUrl: meta?.posterUrl?.trim().isNotEmpty == true
              ? meta!.posterUrl!.trim()
              : null,
          backdropUrl: meta?.backdropUrl?.trim().isNotEmpty == true
              ? meta!.backdropUrl!.trim()
              : null,
        );
        _putCache(key, entry);
        if (entry.posterUrl != null || entry.backdropUrl != null) {
          result[i] = item.copyWith(
            posterUrl: entry.posterUrl,
            backdropUrl: entry.backdropUrl,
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
