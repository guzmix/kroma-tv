import '../services/vod_taxonomy.dart';

enum AppSection { home, live, movies, series, sports }

enum MediaContentType { live, movie, series }

enum VodSortMode { acclaimed, ratingDesc, yearDesc, titleAsc }

extension VodSortModeLabel on VodSortMode {
  String get label {
    switch (this) {
      case VodSortMode.acclaimed:
        return 'Destacadas (Top)';
      case VodSortMode.ratingDesc:
        return 'Mejor nota media';
      case VodSortMode.yearDesc:
        return 'Más recientes';
      case VodSortMode.titleAsc:
        return 'Título A–Z';
    }
  }
}

const String xtreamSeriesUrlPrefix = 'xtream-series://';

/// Derives the Xtream series id stored in legacy placeholder stream URLs.
String? deriveXtreamSeriesIdFromStreamUrl(String? streamUrl) {
  final raw = (streamUrl ?? '').trim();
  if (!raw.startsWith(xtreamSeriesUrlPrefix)) return null;
  final id = raw.substring(xtreamSeriesUrlPrefix.length).trim();
  return id.isEmpty ? null : id;
}

class VodItem {
  final int? id;
  final int playlistId;
  final MediaContentType contentType;
  final String title;
  final String cleanTitle;
  final String normalizedTitle;
  final String groupName;
  final String platform;
  final String canonicalGenre;
  final String streamUrl;
  final String? posterUrl;
  final String? backdropUrl;
  final int? year;
  final double? rating; // Weighted multi-source composite 0..10
  final String? ratingSource;
  final double? imdbRating; // 0..10
  final double? letterboxdRating; // 0..5
  final double? tmdbRating; // 0..10
  final int voteCount;
  final double rankScore; // Bayesian acclaim score for Top 25 & Hero
  final String? plot;
  final String? genres;
  final String? castNames;
  final String? director;
  final String? runtime;
  final String? imdbId;
  final String? xtreamVodId;
  final String? xtreamSeriesId;
  final String? seriesName;
  final int? seasonNumber;
  final int? episodeNumber;
  final String? userAgent;
  final String? referrer;
  final bool isFavorite;
  final bool isWatched;
  final int resumePositionSec;
  final int durationSec;
  final int? lastWatchedMs;
  final bool metadataFetched;

  const VodItem({
    this.id,
    required this.playlistId,
    required this.contentType,
    required this.title,
    required this.cleanTitle,
    required this.normalizedTitle,
    required this.groupName,
    this.platform = 'Otros',
    this.canonicalGenre = 'Otros',
    required this.streamUrl,
    this.posterUrl,
    this.backdropUrl,
    this.year,
    this.rating,
    this.ratingSource,
    this.imdbRating,
    this.letterboxdRating,
    this.tmdbRating,
    this.voteCount = 0,
    this.rankScore = 5.5,
    this.plot,
    this.genres,
    this.castNames,
    this.director,
    this.runtime,
    this.imdbId,
    this.xtreamVodId,
    this.xtreamSeriesId,
    this.seriesName,
    this.seasonNumber,
    this.episodeNumber,
    this.userAgent,
    this.referrer,
    this.isFavorite = false,
    this.isWatched = false,
    this.resumePositionSec = 0,
    this.durationSec = 0,
    this.lastWatchedMs,
    this.metadataFetched = false,
  });

  List<String> get castList => _splitPeople(castNames);
  List<String> get directorList => _splitPeople(director);

  static List<String> _splitPeople(String? raw) =>
      VodTaxonomy.parsePeopleList(raw);

  double get watchProgress {
    if (durationSec <= 0 || resumePositionSec <= 0) return 0.0;
    return (resumePositionSec / durationSec).clamp(0.0, 1.0);
  }

  bool get hasResume =>
      !isWatched && resumePositionSec >= 10 && watchProgress < 0.94;

  bool get isXtreamSeriesStub =>
      streamUrl.startsWith('xtream-series://') &&
      xtreamSeriesId != null &&
      xtreamSeriesId!.isNotEmpty;

  EpisodeIdentity get resolvedEpisodeIdentity =>
      VodSeriesProgressHelper.resolveEpisodeIdentity(this);

  int get effectiveSeasonNumber => resolvedEpisodeIdentity.season;

  int get effectiveEpisodeNumber => resolvedEpisodeIdentity.episode;

  String get episodeCode {
    final id = resolvedEpisodeIdentity;
    return 'T${id.season.toString().padLeft(2, '0')} · E${id.episode.toString().padLeft(2, '0')}';
  }

  String get remainingTimeLabel {
    if (durationSec <= 0 || resumePositionSec <= 0) return '';
    final remMin = ((durationSec - resumePositionSec) / 60).ceil().clamp(1, 999);
    if (remMin >= 60) {
      final h = remMin ~/ 60;
      final m = remMin % 60;
      return 'Quedan ${h}h ${m}m';
    }
    return 'Quedan $remMin min';
  }

  VodItem copyWith({
    int? id,
    int? playlistId,
    MediaContentType? contentType,
    String? title,
    String? cleanTitle,
    String? normalizedTitle,
    String? groupName,
    String? platform,
    String? canonicalGenre,
    String? streamUrl,
    String? posterUrl,
    String? backdropUrl,
    int? year,
    double? rating,
    String? ratingSource,
    double? imdbRating,
    double? letterboxdRating,
    double? tmdbRating,
    int? voteCount,
    double? rankScore,
    String? plot,
    String? genres,
    String? castNames,
    String? director,
    String? runtime,
    String? imdbId,
    String? xtreamVodId,
    String? xtreamSeriesId,
    String? seriesName,
    int? seasonNumber,
    int? episodeNumber,
    String? userAgent,
    String? referrer,
    bool? isFavorite,
    bool? isWatched,
    int? resumePositionSec,
    int? durationSec,
    int? lastWatchedMs,
    bool clearLastWatchedMs = false,
    bool? metadataFetched,
  }) {
    return VodItem(
      id: id ?? this.id,
      playlistId: playlistId ?? this.playlistId,
      contentType: contentType ?? this.contentType,
      title: title ?? this.title,
      cleanTitle: cleanTitle ?? this.cleanTitle,
      normalizedTitle: normalizedTitle ?? this.normalizedTitle,
      groupName: groupName ?? this.groupName,
      platform: platform ?? this.platform,
      canonicalGenre: canonicalGenre ?? this.canonicalGenre,
      streamUrl: streamUrl ?? this.streamUrl,
      posterUrl: posterUrl ?? this.posterUrl,
      backdropUrl: backdropUrl ?? this.backdropUrl,
      year: year ?? this.year,
      rating: rating ?? this.rating,
      ratingSource: ratingSource ?? this.ratingSource,
      imdbRating: imdbRating ?? this.imdbRating,
      letterboxdRating: letterboxdRating ?? this.letterboxdRating,
      tmdbRating: tmdbRating ?? this.tmdbRating,
      voteCount: voteCount ?? this.voteCount,
      rankScore: rankScore ?? this.rankScore,
      plot: plot ?? this.plot,
      genres: genres ?? this.genres,
      castNames: castNames ?? this.castNames,
      director: director ?? this.director,
      runtime: runtime ?? this.runtime,
      imdbId: imdbId ?? this.imdbId,
      xtreamVodId: xtreamVodId ?? this.xtreamVodId,
      xtreamSeriesId: xtreamSeriesId ?? this.xtreamSeriesId,
      seriesName: seriesName ?? this.seriesName,
      seasonNumber: seasonNumber ?? this.seasonNumber,
      episodeNumber: episodeNumber ?? this.episodeNumber,
      userAgent: userAgent ?? this.userAgent,
      referrer: referrer ?? this.referrer,
      isFavorite: isFavorite ?? this.isFavorite,
      isWatched: isWatched ?? this.isWatched,
      resumePositionSec: resumePositionSec ?? this.resumePositionSec,
      durationSec: durationSec ?? this.durationSec,
      lastWatchedMs:
          clearLastWatchedMs ? null : (lastWatchedMs ?? this.lastWatchedMs),
      metadataFetched: metadataFetched ?? this.metadataFetched,
    );
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'playlist_id': playlistId,
        'content_type': contentType.name,
        'title': title,
        'clean_title': cleanTitle,
        'normalized_title': normalizedTitle,
        'group_name': groupName,
        'platform': platform,
        'canonical_genre': canonicalGenre,
        'stream_url': streamUrl,
        'poster_url': posterUrl,
        'backdrop_url': backdropUrl,
        'year': year,
        'rating': rating,
        'rating_source': ratingSource,
        'imdb_rating': imdbRating,
        'letterboxd_rating': letterboxdRating,
        'tmdb_rating': tmdbRating,
        'vote_count': voteCount,
        'rank_score': rankScore,
        'plot': plot,
        'genres': genres,
        'cast_names': castNames,
        'director': director,
        'runtime': runtime,
        'imdb_id': imdbId,
        'xtream_vod_id': xtreamVodId,
        'xtream_series_id': xtreamSeriesId,
        'series_name': seriesName,
        'season_number': seasonNumber,
        'episode_number': episodeNumber,
        'user_agent': userAgent,
        'referrer': referrer,
        'is_favorite': isFavorite ? 1 : 0,
        'is_watched': isWatched ? 1 : 0,
        'resume_position_sec': resumePositionSec,
        'duration_sec': durationSec,
        'last_watched_ms': lastWatchedMs,
        'metadata_fetched': metadataFetched ? 1 : 0,
      };

  factory VodItem.fromMap(Map<String, Object?> map) {
    final typeStr = (map['content_type'] as String?) ?? MediaContentType.movie.name;
    final rawStreamUrl = (map['stream_url'] as String?) ?? '';
    final storedXtreamId = (map['xtream_series_id'] as String?)?.trim() ?? '';
    final resolvedXtreamId = storedXtreamId.isNotEmpty
        ? storedXtreamId
        : deriveXtreamSeriesIdFromStreamUrl(rawStreamUrl);
    return VodItem(
      id: map['id'] as int?,
      playlistId: (map['playlist_id'] as int?) ?? 0,
      contentType: MediaContentType.values.firstWhere(
        (e) => e.name == typeStr,
        orElse: () => MediaContentType.movie,
      ),
      title: (map['title'] as String?) ?? '',
      cleanTitle: (map['clean_title'] as String?) ?? '',
      normalizedTitle: (map['normalized_title'] as String?) ?? '',
      groupName: (map['group_name'] as String?) ?? 'VOD',
      platform: (map['platform'] as String?) ?? 'Otros',
      canonicalGenre: (map['canonical_genre'] as String?) ?? 'Otros',
      streamUrl: rawStreamUrl,
      posterUrl: map['poster_url'] as String?,
      backdropUrl: map['backdrop_url'] as String?,
      year: map['year'] as int?,
      rating: (map['rating'] as num?)?.toDouble(),
      ratingSource: map['rating_source'] as String?,
      imdbRating: (map['imdb_rating'] as num?)?.toDouble(),
      letterboxdRating: (map['letterboxd_rating'] as num?)?.toDouble(),
      tmdbRating: (map['tmdb_rating'] as num?)?.toDouble(),
      voteCount: (map['vote_count'] as int?) ?? 0,
      rankScore: (map['rank_score'] as num?)?.toDouble() ?? 5.5,
      plot: map['plot'] as String?,
      genres: map['genres'] as String?,
      castNames: map['cast_names'] as String?,
      director: map['director'] as String?,
      runtime: map['runtime'] as String?,
      imdbId: map['imdb_id'] as String?,
      xtreamVodId: map['xtream_vod_id'] as String?,
      xtreamSeriesId: resolvedXtreamId,
      seriesName: map['series_name'] as String?,
      seasonNumber: map['season_number'] as int?,
      episodeNumber: map['episode_number'] as int?,
      userAgent: map['user_agent'] as String?,
      referrer: map['referrer'] as String?,
      isFavorite: ((map['is_favorite'] as int?) ?? 0) == 1,
      isWatched: ((map['is_watched'] as int?) ?? 0) == 1,
      resumePositionSec: (map['resume_position_sec'] as int?) ?? 0,
      durationSec: (map['duration_sec'] as int?) ?? 0,
      lastWatchedMs: map['last_watched_ms'] as int?,
      metadataFetched: ((map['metadata_fetched'] as int?) ?? 0) == 1,
    );
  }
}

class SeriesSummary {
  final int playlistId;
  final String seriesName;
  final String normalizedTitle;
  final String groupName;
  final String platform;
  final String canonicalGenre;
  final String? posterUrl;
  final String? backdropUrl;
  final int? year;
  final double? rating;
  final String? ratingSource;
  final double? imdbRating;
  final double? letterboxdRating;
  final double? tmdbRating;
  final int voteCount;
  final double rankScore;
  final String? plot;
  final String? genres;
  final String? castNames;
  final String? director;
  final String? imdbId;
  final String? xtreamSeriesId;
  final int seasonCount;
  final int episodeCount;
  final bool isFavorite;
  final int? lastWatchedMs;
  final bool metadataFetched;

  const SeriesSummary({
    required this.playlistId,
    required this.seriesName,
    required this.normalizedTitle,
    required this.groupName,
    this.platform = 'Otros',
    this.canonicalGenre = 'Otros',
    this.posterUrl,
    this.backdropUrl,
    this.year,
    this.rating,
    this.ratingSource,
    this.imdbRating,
    this.letterboxdRating,
    this.tmdbRating,
    this.voteCount = 0,
    this.rankScore = 5.5,
    this.plot,
    this.genres,
    this.castNames,
    this.director,
    this.imdbId,
    this.xtreamSeriesId,
    required this.seasonCount,
    required this.episodeCount,
    this.isFavorite = false,
    this.lastWatchedMs,
    this.metadataFetched = false,
  });

  bool get isXtreamBacked => xtreamSeriesId != null && xtreamSeriesId!.isNotEmpty;

  List<String> get castList => VodItem._splitPeople(castNames);
  List<String> get directorList => VodItem._splitPeople(director);

  SeriesSummary copyWith({
    int? playlistId,
    String? seriesName,
    String? normalizedTitle,
    String? posterUrl,
    String? backdropUrl,
    int? year,
    double? rating,
    String? ratingSource,
    double? imdbRating,
    double? letterboxdRating,
    double? tmdbRating,
    int? voteCount,
    double? rankScore,
    String? plot,
    String? genres,
    String? castNames,
    String? director,
    String? imdbId,
    String? xtreamSeriesId,
    bool? isFavorite,
    bool? metadataFetched,
  }) {
    return SeriesSummary(
      playlistId: playlistId ?? this.playlistId,
      seriesName: seriesName ?? this.seriesName,
      normalizedTitle: normalizedTitle ?? this.normalizedTitle,
      groupName: groupName,
      platform: platform,
      canonicalGenre: canonicalGenre,
      posterUrl: posterUrl ?? this.posterUrl,
      backdropUrl: backdropUrl ?? this.backdropUrl,
      year: year ?? this.year,
      rating: rating ?? this.rating,
      ratingSource: ratingSource ?? this.ratingSource,
      imdbRating: imdbRating ?? this.imdbRating,
      letterboxdRating: letterboxdRating ?? this.letterboxdRating,
      tmdbRating: tmdbRating ?? this.tmdbRating,
      voteCount: voteCount ?? this.voteCount,
      rankScore: rankScore ?? this.rankScore,
      plot: plot ?? this.plot,
      genres: genres ?? this.genres,
      castNames: castNames ?? this.castNames,
      director: director ?? this.director,
      imdbId: imdbId ?? this.imdbId,
      xtreamSeriesId: xtreamSeriesId ?? this.xtreamSeriesId,
      seasonCount: seasonCount,
      episodeCount: episodeCount,
      isFavorite: isFavorite ?? this.isFavorite,
      lastWatchedMs: lastWatchedMs,
      metadataFetched: metadataFetched ?? this.metadataFetched,
    );
  }
}

class GenreShelfCard {
  final String genre;
  final int count;
  final String? previewImageUrl;

  const GenreShelfCard({
    required this.genre,
    required this.count,
    this.previewImageUrl,
  });
}

class PersonShelfCard {
  final String name;
  final bool isDirector;
  final int count;
  final String? previewImageUrl;

  const PersonShelfCard({
    required this.name,
    required this.isDirector,
    required this.count,
    this.previewImageUrl,
  });
}

class VodHomeData {
  final List<VodItem> heroMovies;
  final List<SeriesSummary> heroSeries;
  final List<VodItem> continueWatching;
  final List<VodItem> latestQualityMovies;
  final List<SeriesSummary> latestQualitySeries;
  final List<VodItem> topMovies;
  final List<SeriesSummary> topSeries;
  final Map<String, int> platformCounts;
  final List<GenreShelfCard> genreCards;
  final Map<String, int> decadeCounts;
  final List<PersonShelfCard> directorCards;
  final List<PersonShelfCard> actorCards;
  final Map<String, List<VodItem>> movieGenreRows;
  final Map<String, List<SeriesSummary>> seriesGenreRows;

  const VodHomeData({
    this.heroMovies = const [],
    this.heroSeries = const [],
    this.continueWatching = const [],
    this.latestQualityMovies = const [],
    this.latestQualitySeries = const [],
    this.topMovies = const [],
    this.topSeries = const [],
    this.platformCounts = const {},
    this.genreCards = const [],
    this.decadeCounts = const {},
    this.directorCards = const [],
    this.actorCards = const [],
    this.movieGenreRows = const {},
    this.seriesGenreRows = const {},
  });

  bool get isEmpty =>
      heroMovies.isEmpty &&
      heroSeries.isEmpty &&
      continueWatching.isEmpty &&
      latestQualityMovies.isEmpty &&
      latestQualitySeries.isEmpty &&
      topMovies.isEmpty &&
      topSeries.isEmpty &&
      platformCounts.isEmpty &&
      genreCards.isEmpty &&
      decadeCounts.isEmpty &&
      directorCards.isEmpty &&
      actorCards.isEmpty &&
      movieGenreRows.isEmpty &&
      seriesGenreRows.isEmpty;

  VodHomeData withPeople({
    List<PersonShelfCard>? directorCards,
    List<PersonShelfCard>? actorCards,
  }) {
    return VodHomeData(
      heroMovies: heroMovies,
      heroSeries: heroSeries,
      continueWatching: continueWatching,
      latestQualityMovies: latestQualityMovies,
      latestQualitySeries: latestQualitySeries,
      topMovies: topMovies,
      topSeries: topSeries,
      platformCounts: platformCounts,
      genreCards: genreCards,
      decadeCounts: decadeCounts,
      directorCards: directorCards ?? this.directorCards,
      actorCards: actorCards ?? this.actorCards,
      movieGenreRows: movieGenreRows,
      seriesGenreRows: seriesGenreRows,
    );
  }

  VodHomeData withLatestQuality({
    List<VodItem>? latestQualityMovies,
    List<SeriesSummary>? latestQualitySeries,
  }) {
    return VodHomeData(
      heroMovies: heroMovies,
      heroSeries: heroSeries,
      continueWatching: continueWatching,
      latestQualityMovies: latestQualityMovies ?? this.latestQualityMovies,
      latestQualitySeries: latestQualitySeries ?? this.latestQualitySeries,
      topMovies: topMovies,
      topSeries: topSeries,
      platformCounts: platformCounts,
      genreCards: genreCards,
      decadeCounts: decadeCounts,
      directorCards: directorCards,
      actorCards: actorCards,
      movieGenreRows: movieGenreRows,
      seriesGenreRows: seriesGenreRows,
    );
  }

  /// Preserves an existing same-day daily Top / Hero selection when upgrading
  /// from lightweight Home data (`getVodHomeDataLite`) to full catalog data
  /// (`getVodHomeData`), preventing mid-session cover reloads on Home.
  VodHomeData withPreservedDailyTop({
    List<VodItem>? heroMovies,
    List<VodItem>? topMovies,
    List<SeriesSummary>? heroSeries,
    List<SeriesSummary>? topSeries,
  }) {
    return VodHomeData(
      heroMovies: heroMovies ?? this.heroMovies,
      heroSeries: heroSeries ?? this.heroSeries,
      continueWatching: continueWatching,
      latestQualityMovies: latestQualityMovies,
      latestQualitySeries: latestQualitySeries,
      topMovies: topMovies ?? this.topMovies,
      topSeries: topSeries ?? this.topSeries,
      platformCounts: platformCounts,
      genreCards: genreCards,
      decadeCounts: decadeCounts,
      directorCards: directorCards,
      actorCards: actorCards,
      movieGenreRows: movieGenreRows,
      seriesGenreRows: seriesGenreRows,
    );
  }

  VodHomeData replaceMovie(VodItem updated) {
    if (updated.id == null) return this;
    List<VodItem> swap(List<VodItem> list) {
      var changed = false;
      final out = list.map((m) {
        if (m.id == updated.id) {
          changed = true;
          return updated;
        }
        return m;
      }).toList();
      return changed ? out : list;
    }

    List<VodItem> swapLatest(List<VodItem> list) {
      var changed = false;
      final out = <VodItem>[];
      for (final m in list) {
        if (m.id == updated.id) {
          changed = true;
          final eff = VodTaxonomy.effectiveQualityRating(
            updated.rating,
            updated.imdbRating,
            updated.tmdbRating,
          );
          final dropForLowQuality =
              (eff != null && eff < VodTaxonomy.latestMovieMinRating) ||
                  (updated.metadataFetched && eff == null);
          if (!dropForLowQuality) {
            out.add(updated);
          }
        } else {
          out.add(m);
        }
      }
      return changed ? out : list;
    }

    final nextRows = <String, List<VodItem>>{};
    for (final entry in movieGenreRows.entries) {
      nextRows[entry.key] = swap(entry.value);
    }

    return VodHomeData(
      heroMovies: swap(heroMovies),
      heroSeries: heroSeries,
      continueWatching: swap(continueWatching),
      latestQualityMovies: swapLatest(latestQualityMovies),
      latestQualitySeries: latestQualitySeries,
      topMovies: swap(topMovies),
      topSeries: topSeries,
      platformCounts: platformCounts,
      genreCards: genreCards,
      decadeCounts: decadeCounts,
      directorCards: directorCards,
      actorCards: actorCards,
      movieGenreRows: nextRows,
      seriesGenreRows: seriesGenreRows,
    );
  }

  /// Inserts, updates, or removes an item in the Continue Watching shelf immediately.
  VodHomeData upsertContinueWatching(VodItem updated) {
    if (updated.id == null) return this;
    final filtered = continueWatching.where((m) => m.id != updated.id).toList();
    final nextCont = updated.hasResume
        ? <VodItem>[updated, ...filtered].take(12).toList()
        : filtered;

    return VodHomeData(
      heroMovies: heroMovies,
      heroSeries: heroSeries,
      continueWatching: nextCont,
      latestQualityMovies: latestQualityMovies,
      latestQualitySeries: latestQualitySeries,
      topMovies: topMovies,
      topSeries: topSeries,
      platformCounts: platformCounts,
      genreCards: genreCards,
      decadeCounts: decadeCounts,
      directorCards: directorCards,
      actorCards: actorCards,
      movieGenreRows: movieGenreRows,
      seriesGenreRows: seriesGenreRows,
    );
  }

  /// Replaces the Continue Watching entry for [seriesName] with [resolvedItem]
  /// (or removes the series if [resolvedItem] is null, e.g. last episode finished).
  VodHomeData upsertSeriesContinueWatching({
    required String seriesName,
    VodItem? resolvedItem,
  }) {
    final targetKey = seriesName.trim().toLowerCase();
    final filtered = continueWatching.where((item) {
      final name = (item.seriesName ?? item.cleanTitle).trim().toLowerCase();
      return name != targetKey;
    }).toList();
    final nextCont = resolvedItem != null
        ? <VodItem>[resolvedItem, ...filtered].take(12).toList()
        : filtered;

    return VodHomeData(
      heroMovies: heroMovies,
      heroSeries: heroSeries,
      continueWatching: nextCont,
      latestQualityMovies: latestQualityMovies,
      latestQualitySeries: latestQualitySeries,
      topMovies: topMovies,
      topSeries: topSeries,
      platformCounts: platformCounts,
      genreCards: genreCards,
      decadeCounts: decadeCounts,
      directorCards: directorCards,
      actorCards: actorCards,
      movieGenreRows: movieGenreRows,
      seriesGenreRows: seriesGenreRows,
    );
  }

  VodHomeData replaceSeries(SeriesSummary updated) {
    List<SeriesSummary> swap(List<SeriesSummary> list) {
      var changed = false;
      final out = list.map((s) {
        if (s.seriesName == updated.seriesName) {
          changed = true;
          return updated;
        }
        return s;
      }).toList();
      return changed ? out : list;
    }

    List<SeriesSummary> swapLatest(List<SeriesSummary> list) {
      var changed = false;
      final out = <SeriesSummary>[];
      for (final s in list) {
        if (s.seriesName == updated.seriesName) {
          changed = true;
          final eff = VodTaxonomy.effectiveQualityRating(
            updated.rating,
            updated.imdbRating,
            updated.tmdbRating,
          );
          final dropForLowQuality =
              (eff != null && eff < VodTaxonomy.latestSeriesFallbackMinRating) ||
                  (updated.metadataFetched && eff == null);
          if (!dropForLowQuality) {
            out.add(updated);
          }
        } else {
          out.add(s);
        }
      }
      return changed ? out : list;
    }

    final nextRows = <String, List<SeriesSummary>>{};
    for (final entry in seriesGenreRows.entries) {
      nextRows[entry.key] = swap(entry.value);
    }

    final targetKey = updated.seriesName.trim().toLowerCase();
    var contChanged = false;
    final nextContinue = continueWatching.map((item) {
      final itemKey = (item.seriesName ?? item.cleanTitle).trim().toLowerCase();
      if (itemKey != targetKey) return item;
      contChanged = true;
      return item.copyWith(
        imdbId: (updated.imdbId != null && updated.imdbId!.trim().isNotEmpty)
            ? updated.imdbId
            : item.imdbId,
        backdropUrl: (updated.backdropUrl != null &&
                updated.backdropUrl!.trim().isNotEmpty)
            ? updated.backdropUrl
            : item.backdropUrl,
        posterUrl:
            (updated.posterUrl != null && updated.posterUrl!.trim().isNotEmpty)
                ? updated.posterUrl
                : item.posterUrl,
        year: updated.year ?? item.year,
        rating: updated.rating ?? item.rating,
        imdbRating: updated.imdbRating ?? item.imdbRating,
        letterboxdRating: updated.letterboxdRating ?? item.letterboxdRating,
        tmdbRating: updated.tmdbRating ?? item.tmdbRating,
        voteCount: updated.voteCount > 0 ? updated.voteCount : item.voteCount,
        genres: (updated.genres != null && updated.genres!.trim().isNotEmpty)
            ? updated.genres
            : item.genres,
        plot: (updated.plot != null && updated.plot!.trim().isNotEmpty)
            ? updated.plot
            : item.plot,
        platform: updated.platform != 'Otros' ? updated.platform : item.platform,
        canonicalGenre: updated.canonicalGenre != 'Otros'
            ? updated.canonicalGenre
            : item.canonicalGenre,
        metadataFetched: updated.metadataFetched || item.metadataFetched,
      );
    }).toList();

    return VodHomeData(
      heroMovies: heroMovies,
      heroSeries: swap(heroSeries),
      continueWatching: contChanged ? nextContinue : continueWatching,
      latestQualityMovies: latestQualityMovies,
      latestQualitySeries: swapLatest(latestQualitySeries),
      topMovies: topMovies,
      topSeries: swap(topSeries),
      platformCounts: platformCounts,
      genreCards: genreCards,
      decadeCounts: decadeCounts,
      directorCards: directorCards,
      actorCards: actorCards,
      movieGenreRows: movieGenreRows,
      seriesGenreRows: nextRows,
    );
  }
}

class EpisodeIdentity {
  final int season;
  final int episode;
  final bool fromTitle;

  const EpisodeIdentity({
    required this.season,
    required this.episode,
    this.fromTitle = false,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EpisodeIdentity &&
          season == other.season &&
          episode == other.episode;

  @override
  int get hashCode => Object.hash(season, episode);

  @override
  String toString() =>
      'S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}';
}

/// Pure helpers for episode ordering, "Continue Watching" series progression,
/// and primary episode resolution in series detail views.
class VodSeriesProgressHelper {
  static final RegExp _titleSeRegex = RegExp(
    r'(?:^|[^a-zA-Z0-9])[ST]\s*0*(\d{1,2})\s*[-._·:\s]*E\s*0*(\d{1,3})(?:$|[^a-zA-Z0-9])',
    caseSensitive: false,
  );
  static final RegExp _titleWordRegex = RegExp(
    r'\b(?:temporada|season|temp\.?)\s*0*(\d{1,2})\s*[-:,·\s]*(?:episodio|episode|cap[ií]tulo|cap\.?|ep\.?)\s*0*(\d{1,3})\b',
    caseSensitive: false,
  );
  static final RegExp _titleXRegex = RegExp(
    r'(?:^|[^a-zA-Z0-9])0*(\d{1,2})[xX]0*(\d{1,3})(?:$|[^a-zA-Z0-9])',
  );
  static final RegExp _titleSingleEpRegex = RegExp(
    r'\b(?:episodio|episode|cap[ií]tulo|cap\.?|ep\.?)\s*0*(\d{1,3})\b',
    caseSensitive: false,
  );

  /// Extracts an explicit `(season, episode)` marker from an episode title when
  /// present (e.g. `S05E03`, `T5 E3`, `T05 · E03`, `5x03`, `Temporada 5 Episodio 3`).
  /// Returns `season == null` when only an episode marker (e.g. `Cap. 03`) exists.
  static ({int? season, int episode})? parseSeasonEpisodeFromTitle(
    String rawTitle,
  ) {
    final title = rawTitle.trim();
    if (title.isEmpty) return null;

    for (final re in [_titleSeRegex, _titleWordRegex, _titleXRegex]) {
      final m = re.firstMatch(title);
      if (m != null) {
        final s = int.tryParse(m.group(1) ?? '');
        final e = int.tryParse(m.group(2) ?? '');
        if (s != null && e != null && s >= 1 && s <= 60 && e >= 1 && e <= 999) {
          return (season: s, episode: e);
        }
      }
    }

    final single = _titleSingleEpRegex.firstMatch(title);
    if (single != null) {
      final e = int.tryParse(single.group(1) ?? '');
      if (e != null && e >= 1 && e <= 999) {
        return (season: null, episode: e);
      }
    }
    return null;
  }

  /// Resolves the canonical `(season, episode)` for an episode, preferring
  /// explicit markers in the episode title when provider metadata is misaligned.
  static EpisodeIdentity resolveEpisodeIdentity(VodItem item) {
    final parsed = parseSeasonEpisodeFromTitle(item.title) ??
        (item.cleanTitle != item.title
            ? parseSeasonEpisodeFromTitle(item.cleanTitle)
            : null);
    if (parsed != null) {
      return EpisodeIdentity(
        season: parsed.season ?? (item.seasonNumber ?? 1),
        episode: parsed.episode,
        fromTitle: true,
      );
    }
    return EpisodeIdentity(
      season: item.seasonNumber ?? 1,
      episode: item.episodeNumber ?? 1,
      fromTitle: false,
    );
  }

  static List<VodItem> sortEpisodes(List<VodItem> episodes) {
    if (episodes.length <= 1) return [...episodes];
    final decorated = [
      for (final ep in episodes) (item: ep, identity: resolveEpisodeIdentity(ep)),
    ];
    decorated.sort((a, b) {
      final sCmp = a.identity.season.compareTo(b.identity.season);
      if (sCmp != 0) return sCmp;
      final eCmp = a.identity.episode.compareTo(b.identity.episode);
      if (eCmp != 0) return eCmp;
      final rawSCmp = (a.item.seasonNumber ?? 1).compareTo(b.item.seasonNumber ?? 1);
      if (rawSCmp != 0) return rawSCmp;
      final rawECmp = (a.item.episodeNumber ?? 1).compareTo(b.item.episodeNumber ?? 1);
      if (rawECmp != 0) return rawECmp;
      return (a.item.id ?? 0).compareTo(b.item.id ?? 0);
    });
    return [for (final d in decorated) d.item];
  }

  static VodItem? findNextEpisode(
    VodItem current,
    List<VodItem> episodes, {
    bool alreadySorted = false,
  }) {
    if (episodes.isEmpty) return null;
    final ordered = alreadySorted ? episodes : sortEpisodes(episodes);
    final curId = resolveEpisodeIdentity(current);
    var idx = -1;
    if (current.id != null) {
      idx = ordered.indexWhere((e) => e.id == current.id);
    }
    if (idx < 0 && current.streamUrl.isNotEmpty) {
      idx = ordered.indexWhere((e) => e.streamUrl == current.streamUrl);
    }
    if (idx < 0) {
      idx = ordered.indexWhere((e) => resolveEpisodeIdentity(e) == curId);
    }
    if (idx < 0 || idx + 1 >= ordered.length) return null;
    for (var i = idx + 1; i < ordered.length; i++) {
      final cand = ordered[i];
      final candId = resolveEpisodeIdentity(cand);
      if (curId.fromTitle && candId.fromTitle && candId == curId) {
        continue;
      }
      return cand;
    }
    return null;
  }

  /// Resolves the single item to show in "Continuar viendo" for a series:
  /// - If the most recently active episode is in progress (`hasResume`), return it.
  /// - If the most recently active episode is completed (`isWatched`), return the
  ///   next episode starting at 0:00 (inheriting `lastWatchedMs` for shelf ordering).
  /// - If it was the last available episode (or no active episode exists), return null.
  static VodItem? resolveSeriesContinueItem(
    List<VodItem> seriesEpisodes, {
    bool alreadySorted = false,
  }) {
    if (seriesEpisodes.isEmpty) return null;
    final ordered = alreadySorted ? seriesEpisodes : sortEpisodes(seriesEpisodes);

    final active = [
      for (final e in ordered)
        if (e.lastWatchedMs != null &&
            e.lastWatchedMs! > 0 &&
            (e.hasResume || e.isWatched))
          (item: e, identity: resolveEpisodeIdentity(e)),
    ];
    if (active.isEmpty) return null;

    active.sort((a, b) {
      final tsCmp =
          (b.item.lastWatchedMs ?? 0).compareTo(a.item.lastWatchedMs ?? 0);
      if (tsCmp != 0) return tsCmp;
      final sCmp = b.identity.season.compareTo(a.identity.season);
      if (sCmp != 0) return sCmp;
      return b.identity.episode.compareTo(a.identity.episode);
    });

    final latest = active.first.item;
    if (latest.hasResume) {
      return _inheritSeriesMetadata(latest, ordered);
    }

    if (latest.isWatched) {
      final next = findNextEpisode(latest, ordered, alreadySorted: true);
      if (next == null) return null;
      if (next.hasResume) return _inheritSeriesMetadata(next, ordered);
      if (next.isWatched) {
        // Walk forward to first unwatched episode after latest, if any.
        final latestIdx = ordered.indexOf(latest);
        for (var i = latestIdx + 1; i < ordered.length; i++) {
          final cand = ordered[i];
          if (cand.hasResume) return _inheritSeriesMetadata(cand, ordered);
          if (!cand.isWatched) {
            return _inheritSeriesMetadata(
              cand.copyWith(
                resumePositionSec: 0,
                lastWatchedMs: latest.lastWatchedMs,
              ),
              ordered,
            );
          }
        }
        return null;
      }
      return _inheritSeriesMetadata(
        next.copyWith(
          resumePositionSec: 0,
          lastWatchedMs: latest.lastWatchedMs,
        ),
        ordered,
      );
    }

    return null;
  }

  /// Propagates missing series-level artwork, IMDb ID (for transparent title
  /// logos), rating, genres, year, and synopsis from sibling rows of the same
  /// series onto the resolved continue-watching episode.
  static VodItem _inheritSeriesMetadata(VodItem target, List<VodItem> peers) {
    String? pickStr(String? cur, String? Function(VodItem) getter) {
      if (cur != null && cur.trim().isNotEmpty) return cur;
      for (final p in peers) {
        final v = getter(p);
        if (v != null && v.trim().isNotEmpty) return v;
      }
      return cur;
    }

    int? pickInt(int? cur, int? Function(VodItem) getter) {
      if (cur != null && cur > 0) return cur;
      for (final p in peers) {
        final v = getter(p);
        if (v != null && v > 0) return v;
      }
      return cur;
    }

    double? pickDouble(double? cur, double? Function(VodItem) getter) {
      if (cur != null && cur > 0) return cur;
      for (final p in peers) {
        final v = getter(p);
        if (v != null && v > 0) return v;
      }
      return cur;
    }

    var bestVotes = target.voteCount;
    var bestPlatform = target.platform;
    var bestGenre = target.canonicalGenre;
    var anyFetched = target.metadataFetched;
    for (final p in peers) {
      if (p.voteCount > bestVotes) bestVotes = p.voteCount;
      if (bestPlatform == 'Otros' && p.platform != 'Otros') {
        bestPlatform = p.platform;
      }
      if (bestGenre == 'Otros' && p.canonicalGenre != 'Otros') {
        bestGenre = p.canonicalGenre;
      }
      if (p.metadataFetched) anyFetched = true;
    }

    return target.copyWith(
      imdbId: pickStr(target.imdbId, (p) => p.imdbId),
      backdropUrl: pickStr(target.backdropUrl, (p) => p.backdropUrl),
      posterUrl: pickStr(target.posterUrl, (p) => p.posterUrl),
      plot: pickStr(target.plot, (p) => p.plot),
      genres: pickStr(target.genres, (p) => p.genres),
      year: pickInt(target.year, (p) => p.year),
      rating: pickDouble(target.rating, (p) => p.rating),
      imdbRating: pickDouble(target.imdbRating, (p) => p.imdbRating),
      letterboxdRating:
          pickDouble(target.letterboxdRating, (p) => p.letterboxdRating),
      tmdbRating: pickDouble(target.tmdbRating, (p) => p.tmdbRating),
      voteCount: bestVotes,
      platform: bestPlatform,
      canonicalGenre: bestGenre,
      metadataFetched: anyFetched,
    );
  }

  /// Picks the episode that the primary CTA in SeriesDetailDialog should play:
  /// 1) Most recent in-progress episode (`hasResume`),
  /// 2) Next unwatched episode after the latest watched episode,
  /// 3) First unwatched episode,
  /// 4) First episode of the series (replay).
  static VodItem? resolveSeriesPrimaryPlayEpisode(
    List<VodItem> seriesEpisodes, {
    bool alreadySorted = false,
  }) {
    if (seriesEpisodes.isEmpty) return null;
    final ordered = alreadySorted ? seriesEpisodes : sortEpisodes(seriesEpisodes);

    VodItem? latestInProgress;
    var latestInProgressTs = -1;
    for (final e in ordered) {
      if (e.hasResume) {
        final ts = e.lastWatchedMs ?? 0;
        if (latestInProgress == null || ts > latestInProgressTs) {
          latestInProgress = e;
          latestInProgressTs = ts;
        }
      }
    }
    if (latestInProgress != null) return latestInProgress;

    final watched = [
      for (final e in ordered)
        if (e.isWatched) (item: e, identity: resolveEpisodeIdentity(e)),
    ];
    if (watched.isNotEmpty) {
      watched.sort((a, b) {
        final tsCmp =
            (b.item.lastWatchedMs ?? 0).compareTo(a.item.lastWatchedMs ?? 0);
        if (tsCmp != 0) return tsCmp;
        final sCmp = b.identity.season.compareTo(a.identity.season);
        if (sCmp != 0) return sCmp;
        return b.identity.episode.compareTo(a.identity.episode);
      });
      final latestWatched = watched.first.item;
      final latestIdx = ordered.indexOf(latestWatched);
      for (var i = latestIdx + 1; i < ordered.length; i++) {
        if (!ordered[i].isWatched) return ordered[i];
      }
      for (final e in ordered) {
        if (!e.isWatched) return e;
      }
    }

    return ordered.first;
  }
}
