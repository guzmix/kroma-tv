import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/constants/app_constants.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../../core/utils/platform_capabilities.dart';
import '../db/app_database.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/playlist_source.dart';
import '../models/subtitle_settings.dart';
import '../models/vod_audio_subtitle_pref.dart';
import '../models/vod_item.dart';
import '../services/episode_segments_service.dart';
import '../parsers/m3u_parser.dart';
import '../parsers/xmltv_parser.dart';
import '../parsers/xtream_client.dart';
import '../services/media_metadata_service.dart';
import '../services/vod_taxonomy.dart';

class ImportProgress {
  final String message;
  final int? channelsCount;
  final int? epgProgramsCount;

  const ImportProgress(
    this.message, {
    this.channelsCount,
    this.epgProgramsCount,
  });
}

class IptvRepository {
  final AppDatabase _db;
  final http.Client? xtreamHttpClient;
  final Duration xtreamTimeout;
  final Duration xtreamRetryBackoff;
  final int xtreamMaxAttempts;

  IptvRepository({
    AppDatabase? db,
    this.xtreamHttpClient,
    this.xtreamTimeout = const Duration(seconds: 20),
    this.xtreamRetryBackoff = const Duration(milliseconds: 500),
    this.xtreamMaxAttempts = 3,
  }) : _db = db ?? AppDatabase.instance;

  Future<List<PlaylistSource>> getPlaylists() => _db.getPlaylists();

  Future<List<ChannelGroupSummary>> getGroupSummaries({
    bool includeHidden = false,
    int? playlistId,
  }) =>
      _db.getGroupSummaries(
        includeHidden: includeHidden,
        playlistId: playlistId,
      );

  Future<List<Channel>> getChannelsForGroup(
    String groupKey, {
    int? playlistId,
  }) =>
      _db.getChannelsForGroup(groupKey, playlistId: playlistId);

  Future<Map<String, EpgProgram>> getNowPlayingMap() => _db.getNowPlayingMap();

  Future<Map<String, List<EpgProgram>>> getEpgWindowMap(
    DateTime fromUtc,
    DateTime toUtc,
  ) =>
      _db.getEpgWindowMap(fromUtc, toUtc);

  Future<List<EpgProgram>> getVerticalEpgForChannel(Channel channel) =>
      _db.getVerticalEpgForChannel(channel);

  Future<void> clearRecents() => _db.clearRecents();

  Future<List<SearchHit>> searchChannelsAndEpg(
    String query, {
    int? playlistId,
  }) =>
      _db.searchChannelsAndEpg(query, playlistId: playlistId);

  Future<UnifiedSearchResults> searchUnified(
    String query, {
    int? playlistId,
  }) =>
      _db.searchUnified(query, playlistId: playlistId);

  Future<void> toggleFavorite(Channel channel) async {
    if (channel.id == null) return;
    await _db.setChannelFavorite(channel.id!, !channel.isFavorite);
  }

  Future<void> markWatched(Channel channel) async {
    if (channel.id == null) return;
    await _db.markChannelWatched(channel.id!);
  }

  Future<void> toggleGroupHidden(String groupName) =>
      _db.toggleGroupHidden(groupName);

  Future<void> setChannelQualityOverride(int channelId, String? presetName) =>
      _db.setChannelQualityOverride(channelId, presetName);

  Future<void> deletePlaylist(int playlistId) => _db.deletePlaylist(playlistId);

  Future<int> getEpgProgramCount() => _db.getEpgProgramCount();

  Future<List<Channel>> getChannelVariants(Channel channel) =>
      _db.getChannelVariants(channel);

  // ---- VOD Movies & Series ----

  Future<(int movies, int series)> getVodCounts({int? playlistId}) =>
      _db.getVodCounts(playlistId: playlistId);

  Future<List<ChannelGroupSummary>> getVodGroupSummaries(
    MediaContentType type, {
    int? playlistId,
  }) =>
      _db.getVodGroupSummaries(type, playlistId: playlistId);

  Future<List<VodItem>> getMoviesForGroup(
    String groupKey,
    VodSortMode sortMode, {
    int? playlistId,
  }) =>
      _db.getMoviesForGroup(groupKey, sortMode, playlistId: playlistId);

  Future<List<SeriesSummary>> getSeriesSummariesForGroup(
    String groupKey,
    VodSortMode sortMode, {
    int? playlistId,
  }) =>
      _db.getSeriesSummariesForGroup(groupKey, sortMode, playlistId: playlistId);

  Future<VodHomeData> getVodHomeData(
    MediaContentType type, {
    int? playlistId,
  }) =>
      _db.getVodHomeData(type, playlistId: playlistId);

  Future<({List<PersonShelfCard> directors, List<PersonShelfCard> actors})>
      queryPeopleShelves(
    MediaContentType type, {
    int? playlistId,
  }) =>
          _db.queryPeopleShelves(type, playlistId: playlistId);

  Future<List<VodItem>> queryUnifiedMovies({
    int? playlistId,
    String? platform,
    String? genre,
    String? decadeId,
    String? person,
    bool onlyFavorites = false,
    String? searchQuery,
    VodSortMode sortMode = VodSortMode.acclaimed,
    int limit = 250,
  }) =>
      _db.queryUnifiedMovies(
        playlistId: playlistId,
        platform: platform,
        genre: genre,
        decadeId: decadeId,
        person: person,
        onlyFavorites: onlyFavorites,
        searchQuery: searchQuery,
        sortMode: sortMode,
        limit: limit,
      );

  Future<List<SeriesSummary>> queryUnifiedSeries({
    int? playlistId,
    String? platform,
    String? genre,
    String? decadeId,
    String? person,
    bool onlyFavorites = false,
    String? searchQuery,
    VodSortMode sortMode = VodSortMode.acclaimed,
    int limit = 250,
  }) =>
      _db.queryUnifiedSeries(
        playlistId: playlistId,
        platform: platform,
        genre: genre,
        decadeId: decadeId,
        person: person,
        onlyFavorites: onlyFavorites,
        searchQuery: searchQuery,
        sortMode: sortMode,
        limit: limit,
      );

  Future<List<VodItem>> getEpisodesForSeries(
    String seriesName, {
    int? playlistId,
    SeriesSummary? seriesSummary,
  }) async {
    final cleanName = seriesName.trim();
    final preferredPlaylistId = playlistId ?? seriesSummary?.playlistId;
    final cached = await _db.getEpisodesForSeries(
      cleanName,
      playlistId: preferredPlaylistId,
    );
    if (cached.isNotEmpty) return cached;
    if (preferredPlaylistId != null) {
      final anyCached = await _db.getEpisodesForSeries(cleanName);
      if (anyCached.isNotEmpty) return anyCached;
    }

    // Resolve the summary on-demand (also from the player path, which does not
    // pass one) so Xtream series can always fetch and cache their episodes.
    final summary = seriesSummary ??
        await _db.getSeriesSummaryByName(
          cleanName,
          playlistId: preferredPlaylistId,
        );

    // Prefer the DB rows that own an Xtream series id, ordered with preferred
    // playlist first and newest playlists next so we can fall back if one
    // provider host rejects `get_series_info` (e.g. HTTP 404).
    final xtreamRefs = await _db.findAllXtreamSeriesReferences(
      cleanName,
      normalizedTitle: summary?.normalizedTitle,
      preferredPlaylistId: preferredPlaylistId ?? summary?.playlistId,
    );
    final candidates = <({int playlistId, String xtreamSeriesId})>[
      ...xtreamRefs,
    ];
    if (candidates.isEmpty &&
        summary != null &&
        summary.isXtreamBacked &&
        summary.xtreamSeriesId != null &&
        summary.xtreamSeriesId!.trim().isNotEmpty) {
      candidates.add((
        playlistId: summary.playlistId,
        xtreamSeriesId: summary.xtreamSeriesId!.trim(),
      ));
    }
    if (candidates.isEmpty) {
      return const [];
    }

    final playlists = await _db.getPlaylists();
    final playlistsById = <int, PlaylistSource>{
      for (final p in playlists)
        if (p.id != null) p.id!: p,
    };
    final singleXtreamFallback = () {
      final xt = playlists.where((p) => p.hasXtreamCredentials).toList();
      return xt.length == 1 ? xt.first : null;
    }();

    final targetName = (summary != null && summary.seriesName.trim().isNotEmpty)
        ? summary.seriesName.trim()
        : cleanName;

    XtreamSeriesEpisodesException? lastError;
    var attemptedAny = false;
    final attemptedPlIds = <int>{};

    for (final ref in candidates) {
      var pl = playlistsById[ref.playlistId];
      if (pl == null || !pl.hasXtreamCredentials) {
        pl = singleXtreamFallback;
      }
      if (pl == null || pl.id == null || !pl.hasXtreamCredentials) continue;
      if (!attemptedPlIds.add(pl.id!)) continue;

      attemptedAny = true;
      final fetchSummary = (summary ??
              SeriesSummary(
                playlistId: pl.id!,
                seriesName: targetName,
                normalizedTitle: ChannelNameNormalizer.normalize(targetName),
                groupName: 'Series',
                seasonCount: 1,
                episodeCount: 0,
              ))
          .copyWith(
            playlistId: pl.id,
            xtreamSeriesId: ref.xtreamSeriesId.trim(),
          );

      try {
        final fetched = await XtreamClient.fetchSeriesEpisodes(
          serverUrl: pl.xtreamServerUrl!,
          username: pl.xtreamUsername!,
          password: pl.xtreamPassword!,
          playlistId: pl.id!,
          series: fetchSummary,
          userAgent: pl.userAgent,
          httpClient: xtreamHttpClient,
          maxAttempts: xtreamMaxAttempts,
          timeout: xtreamTimeout,
          retryBackoff: xtreamRetryBackoff,
        );
        if (fetched.isNotEmpty) {
          await _db.replaceSeriesEpisodes(pl.id!, targetName, fetched);
          final result = await _db.getEpisodesForSeries(
            targetName,
            playlistId: pl.id,
          );
          if (result.isNotEmpty) return result;
          return fetched;
        }
      } on XtreamSeriesEpisodesException catch (e) {
        lastError = e;
      }
    }

    if (!attemptedAny) {
      throw const XtreamSeriesEpisodesException(
        'La lista de esta serie no tiene credenciales Xtream válidas para cargar los episodios.',
      );
    }
    if (lastError != null) throw lastError;
    return const [];
  }

  /// Auto-detects embedded Xtream credentials on an already-imported playlist and hydrates its Movies & Series.
  Future<int> hydrateXtreamVodForExistingPlaylist(PlaylistSource playlist) async {
    if (playlist.id == null) return 0;
    final (mCnt, sCnt) = await _db.getVodCounts(playlistId: playlist.id);
    if (mCnt > 0 || sCnt > 0) return mCnt + sCnt;

    XtreamCredentials? creds;
    if (playlist.hasXtreamCredentials) {
      creds = XtreamCredentials(
        serverUrl: playlist.xtreamServerUrl!,
        username: playlist.xtreamUsername!,
        password: playlist.xtreamPassword!,
      );
    } else {
      final sampleUrls = await _db.getSampleChannelUrlsForPlaylist(playlist.id!);
      creds = XtreamClient.detectCredentials(
        playlistUrl: playlist.type == PlaylistType.m3uUrl ? playlist.urlOrPath : null,
        sampleStreamUrls: sampleUrls,
      );
      if (creds != null) {
        await _db.updatePlaylist(
          playlist.copyWith(
            xtreamServerUrl: creds.serverUrl,
            xtreamUsername: creds.username,
            xtreamPassword: creds.password,
          ),
        );
      }
    }

    if (creds == null) return 0;
    final vodItems = await XtreamClient.fetchVodAndSeriesCatalog(
      serverUrl: creds.serverUrl,
      username: creds.username,
      password: creds.password,
      playlistId: playlist.id!,
      userAgent: playlist.userAgent,
    );
    if (vodItems.isEmpty) return 0;
    await _db.replacePlaylistVodItems(playlist.id!, vodItems);
    return vodItems.length;
  }

  Future<void> toggleVodFavorite(VodItem item) async {
    if (item.id == null) return;
    await _db.setVodFavorite(item.id!, !item.isFavorite);
  }

  Future<void> toggleSeriesFavorite(SeriesSummary series) =>
      _db.setSeriesFavorite(series.seriesName, !series.isFavorite);

  Future<void> saveVodResume(
    int vodId,
    int posSec,
    int durSec, {
    bool isWatched = false,
  }) =>
      _db.updateVodResume(
        vodId: vodId,
        positionSec: posSec,
        durationSec: durSec,
        isWatched: isWatched,
      );

  Future<int?> setEpisodesWatched(
    List<VodItem> episodes, {
    required bool watched,
  }) async {
    final ids = episodes.map((e) => e.id).whereType<int>().toList();
    if (ids.isEmpty) return null;
    return _db.setVodEpisodesWatched(ids, watched: watched);
  }

  Future<void> clearVodResume(VodItem item) => _db.clearVodResume(item);

  Future<SeriesAudioSubtitlePref?> getSeriesAudioPref(String seriesKey) =>
      _db.getSeriesAudioPref(seriesKey);

  Future<void> saveSeriesAudioPref(SeriesAudioSubtitlePref pref) =>
      _db.saveSeriesAudioPref(pref);

  Future<SubtitleSettings> getSubtitleSettings() => _db.getSubtitleSettings();

  Future<void> saveSubtitleSettings(SubtitleSettings settings) =>
      _db.saveSubtitleSettings(settings);

  Future<EpisodeSegments?> getCachedEpisodeSegments(String cacheKey) =>
      _db.getCachedEpisodeSegments(cacheKey);

  Future<void> saveCachedEpisodeSegments(
    String cacheKey,
    EpisodeSegments segments,
  ) =>
      _db.saveCachedEpisodeSegments(cacheKey, segments);

  Future<SeriesSummary?> getSeriesSummaryByName(
    String seriesName, {
    int? playlistId,
  }) =>
      _db.getSeriesSummaryByName(seriesName, playlistId: playlistId);

  Future<List<VodItem>> searchVodItems(String query) =>
      _db.searchVodItems(query);

  Future<List<VodItem>> getMoviesPendingCredits({
    int? playlistId,
    int limit = 160,
  }) =>
      _db.getMoviesPendingCredits(playlistId: playlistId, limit: limit);

  static String? _mergePeopleStrings(
    String? primary,
    String? secondary, {
    int limit = 15,
  }) {
    final combined = <String>[
      ...VodTaxonomy.parsePeopleList(primary),
      ...VodTaxonomy.parsePeopleList(secondary),
    ];
    if (combined.isEmpty) return null;
    final seen = <String>{};
    final out = <String>[];
    for (final name in combined) {
      final key = VodTaxonomy.normalizePersonKey(name);
      if (key.isEmpty || !seen.add(key)) continue;
      out.add(name);
      if (out.length >= limit) break;
    }
    return out.isEmpty ? null : out.join(', ');
  }

  /// Fast, lightweight background credits hydrator: fetches cast & director via Xtream
  /// `get_vod_info` first (accurate Spanish TMDB match by vod_id), falling back to Cinemeta
  /// JSON without heavy Letterboxd HTML scraping. Returns true if credits were newly saved.
  Future<bool> hydrateMovieCreditsFast(
    VodItem item, {
    Map<int, PlaylistSource>? playlistMap,
  }) async {
    if (item.id == null) return false;
    final missingCast = item.castNames == null || item.castNames!.trim().isEmpty;
    final missingDir = item.director == null || item.director!.trim().isEmpty;
    if (!missingCast && !missingDir) return false;

    XtreamVodDetail? xtDetail;
    if (item.xtreamVodId != null && item.xtreamVodId!.isNotEmpty) {
      PlaylistSource? pl = playlistMap?[item.playlistId];
      if (pl == null) {
        final playlists = await _db.getPlaylists();
        pl = playlists.where((p) => p.id == item.playlistId).firstOrNull;
      }
      if (pl != null && pl.hasXtreamCredentials) {
        xtDetail = await XtreamClient.fetchVodDetails(
          serverUrl: pl.xtreamServerUrl!,
          username: pl.xtreamUsername!,
          password: pl.xtreamPassword!,
          vodId: item.xtreamVodId!,
          userAgent: pl.userAgent,
        );
      }
    }

    var bestCast = _mergePeopleStrings(xtDetail?.castNames, item.castNames);
    var bestDirector = _mergePeopleStrings(
      xtDetail?.director,
      item.director,
      limit: 4,
    );
    EnrichedMediaMetadata? meta;

    if ((bestCast == null || bestCast.isEmpty) &&
        (bestDirector == null || bestDirector.isEmpty)) {
      meta = await MediaMetadataService.instance.fetchMetadata(
        type: MediaContentType.movie,
        title: item.cleanTitle,
        year: item.year ?? xtDetail?.year,
        existingTmdbRating: item.tmdbRating ?? xtDetail?.rating ?? item.rating,
        includeLetterboxd: false,
      );
      bestCast = _mergePeopleStrings(bestCast, meta?.castNames);
      bestDirector = _mergePeopleStrings(bestDirector, meta?.director, limit: 4);
    }

    final foundCredits = (bestCast != null && bestCast.isNotEmpty) ||
        (bestDirector != null && bestDirector.isNotEmpty);
    if (!foundCredits && xtDetail == null && meta == null) return false;

    final bestPlot = (xtDetail?.plot != null && xtDetail!.plot!.trim().isNotEmpty)
        ? xtDetail.plot!.trim()
        : (meta?.plot ?? item.plot);
    final bestGenres = (xtDetail?.genres != null && xtDetail!.genres!.isNotEmpty)
        ? xtDetail.genres
        : (meta?.genres ?? item.genres);
    final bestBackdrop =
        xtDetail?.backdropUrl ?? meta?.backdropUrl ?? item.backdropUrl;
    final bestYear = item.year ?? xtDetail?.year ?? meta?.year;
    final canonicalGenre = item.canonicalGenre != 'Otros'
        ? item.canonicalGenre
        : VodTaxonomy.extractCanonicalGenre(item.groupName, apiGenres: bestGenres);

    await _db.updateVodMetadata(
      vodId: item.id!,
      rating: meta?.compositeRating ?? item.rating,
      ratingSource: meta?.ratingSource ?? item.ratingSource,
      imdbRating: meta?.imdbRating ?? item.imdbRating,
      tmdbRating: item.tmdbRating ?? xtDetail?.rating,
      backdropUrl: bestBackdrop,
      year: bestYear,
      plot: bestPlot,
      genres: bestGenres,
      canonicalGenre: canonicalGenre,
      castNames: bestCast,
      director: bestDirector,
      runtime: xtDetail?.runtime ?? meta?.runtime ?? item.runtime,
      imdbId: meta?.imdbId,
    );
    return foundCredits;
  }

  /// Lazily enriches a movie with multi-source ratings (IMDb + Letterboxd + TMDB) + Spanish plot/backdrop,
  /// computing a Bayesian popularity-weighted rank score and caching permanently in SQLite.
  Future<VodItem> enrichMovie(VodItem item, {bool fetchDetailPlot = false}) async {
    if (item.id == null) return item;
    final missingCast = item.castNames == null || item.castNames!.trim().isEmpty;
    final missingDirector = item.director == null || item.director!.trim().isEmpty;
    final missingPlot = item.plot == null || item.plot!.trim().isEmpty;
    if (item.metadataFetched &&
        (!fetchDetailPlot || (!missingPlot && !missingCast && !missingDirector))) {
      return item;
    }

    XtreamVodDetail? xtDetail;
    final shouldFetchXtream =
        (fetchDetailPlot || missingCast || missingDirector) &&
            item.xtreamVodId != null &&
            item.xtreamVodId!.isNotEmpty;
    if (shouldFetchXtream) {
      final playlists = await _db.getPlaylists();
      final pl = playlists.where((p) => p.id == item.playlistId).firstOrNull;
      if (pl != null && pl.hasXtreamCredentials) {
        xtDetail = await XtreamClient.fetchVodDetails(
          serverUrl: pl.xtreamServerUrl!,
          username: pl.xtreamUsername!,
          password: pl.xtreamPassword!,
          vodId: item.xtreamVodId!,
          userAgent: pl.userAgent,
        );
      }
    }

    final tmdbScore = item.tmdbRating ?? xtDetail?.rating ?? item.rating;
    final meta = await MediaMetadataService.instance.fetchMetadata(
      type: MediaContentType.movie,
      title: item.cleanTitle,
      year: item.year ?? xtDetail?.year,
      existingTmdbRating: tmdbScore,
      includeLetterboxd: fetchDetailPlot || !PlatformCapabilities.isAndroid,
    );

    final imdbScore = meta?.imdbRating ?? item.imdbRating;
    final lbScore5 = meta?.letterboxdRating5 ?? item.letterboxdRating;
    final votes = (meta?.voteCount ?? 0) > item.voteCount
        ? meta!.voteCount
        : item.voteCount;
    final composite = VodTaxonomy.computeCompositeRating(
          imdbRating: imdbScore,
          letterboxdRating5: lbScore5,
          tmdbRating: tmdbScore,
        ) ??
        item.rating;

    final bestPlot = (xtDetail?.plot != null && xtDetail!.plot!.trim().isNotEmpty)
        ? xtDetail.plot!.trim()
        : (meta?.plot ?? item.plot);
    final bestGenres = (xtDetail?.genres != null && xtDetail!.genres!.isNotEmpty)
        ? xtDetail.genres
        : (meta?.genres ?? item.genres);
    final bestCast = _mergePeopleStrings(
      xtDetail?.castNames,
      _mergePeopleStrings(meta?.castNames, item.castNames),
    );
    final bestDirector = _mergePeopleStrings(
      xtDetail?.director,
      _mergePeopleStrings(meta?.director, item.director, limit: 4),
      limit: 4,
    );
    final bestRuntime = xtDetail?.runtime ?? meta?.runtime ?? item.runtime;
    final bestBackdrop =
        xtDetail?.backdropUrl ?? meta?.backdropUrl ?? item.backdropUrl;
    final bestPoster = (item.posterUrl != null && item.posterUrl!.startsWith('http'))
        ? item.posterUrl
        : (xtDetail?.posterUrl ?? meta?.posterUrl ?? item.posterUrl);
    final bestYear = item.year ?? xtDetail?.year ?? meta?.year;
    final canonicalGenre = item.canonicalGenre != 'Otros'
        ? item.canonicalGenre
        : VodTaxonomy.extractCanonicalGenre(item.groupName, apiGenres: bestGenres);

    final newRank = VodTaxonomy.computeRankScore(
      cleanTitle: item.cleanTitle,
      rawGroup: item.groupName,
      compositeRating: composite,
      imdbRating: imdbScore,
      letterboxdRating5: lbScore5,
      tmdbRating: tmdbScore,
      voteCount: votes,
      year: bestYear,
      hasPoster: bestPoster != null,
    );

    final src = meta?.ratingSource ?? item.ratingSource;

    await _db.updateVodMetadata(
      vodId: item.id!,
      rating: composite,
      ratingSource: src,
      imdbRating: imdbScore,
      letterboxdRating: lbScore5,
      tmdbRating: tmdbScore,
      voteCount: votes,
      rankScore: newRank,
      posterUrl: bestPoster,
      backdropUrl: bestBackdrop,
      year: bestYear,
      plot: bestPlot,
      genres: bestGenres,
      canonicalGenre: canonicalGenre,
      castNames: bestCast,
      director: bestDirector,
      runtime: bestRuntime,
      imdbId: meta?.imdbId,
    );

    return item.copyWith(
      rating: composite,
      ratingSource: src,
      imdbRating: imdbScore,
      letterboxdRating: lbScore5,
      tmdbRating: tmdbScore,
      voteCount: votes,
      rankScore: newRank,
      posterUrl: bestPoster,
      backdropUrl: bestBackdrop,
      year: bestYear,
      plot: bestPlot,
      genres: bestGenres,
      canonicalGenre: canonicalGenre,
      castNames: bestCast,
      director: bestDirector,
      runtime: bestRuntime,
      imdbId: meta?.imdbId ?? item.imdbId,
      metadataFetched: true,
    );
  }

  /// Lazily enriches a Series with multi-source IMDb + TMDB/TVMaze rating, backdrop, synopsis & cast.
  Future<SeriesSummary> enrichSeries(
    SeriesSummary series, {
    bool fetchCastIfMissing = false,
  }) async {
    final missingCast =
        series.castNames == null || series.castNames!.trim().isEmpty;
    if (series.metadataFetched && (!fetchCastIfMissing || !missingCast)) {
      return series;
    }
    final tmdbScore = series.tmdbRating ?? series.rating;
    final meta = await MediaMetadataService.instance.fetchMetadata(
      type: MediaContentType.series,
      title: series.seriesName,
      year: series.year,
      existingTmdbRating: tmdbScore,
      includeLetterboxd: false,
    );

    final imdbScore = meta?.imdbRating ?? series.imdbRating;
    final composite = VodTaxonomy.computeCompositeRating(
          imdbRating: imdbScore,
          tmdbRating: tmdbScore,
        ) ??
        series.rating;
    final bestPoster = (series.posterUrl != null && series.posterUrl!.startsWith('http'))
        ? series.posterUrl
        : (meta?.posterUrl ?? series.posterUrl);
    final bestBackdrop = (series.backdropUrl != null && series.backdropUrl!.startsWith('http'))
        ? series.backdropUrl
        : (meta?.backdropUrl ?? series.backdropUrl);
    final bestPlot = (series.plot != null && series.plot!.trim().isNotEmpty)
        ? series.plot
        : (meta?.plot ?? series.plot);
    final bestGenres = (series.genres != null && series.genres!.isNotEmpty)
        ? series.genres
        : (meta?.genres ?? series.genres);
    final bestCast = (series.castNames != null &&
            series.castNames!.trim().isNotEmpty)
        ? series.castNames
        : meta?.castNames;
    final bestDirector = (series.director != null &&
            series.director!.trim().isNotEmpty)
        ? series.director
        : meta?.director;
    final bestYear = series.year ?? meta?.year;
    final canonicalGenre = series.canonicalGenre != 'Otros'
        ? series.canonicalGenre
        : VodTaxonomy.extractCanonicalGenre(series.groupName, apiGenres: bestGenres);

    final newRank = VodTaxonomy.computeRankScore(
      cleanTitle: series.seriesName,
      rawGroup: series.groupName,
      compositeRating: composite,
      imdbRating: imdbScore,
      tmdbRating: tmdbScore,
      year: bestYear,
      hasPoster: bestPoster != null,
    );

    final src = meta?.ratingSource ?? series.ratingSource;

    await _db.updateSeriesMetadata(
      seriesName: series.seriesName,
      rating: composite,
      ratingSource: src,
      imdbRating: imdbScore,
      tmdbRating: tmdbScore,
      rankScore: newRank,
      posterUrl: bestPoster,
      backdropUrl: bestBackdrop,
      year: bestYear,
      plot: bestPlot,
      genres: bestGenres,
      canonicalGenre: canonicalGenre,
      castNames: bestCast,
      director: bestDirector,
      imdbId: meta?.imdbId,
    );

    return series.copyWith(
      rating: composite,
      ratingSource: src,
      imdbRating: imdbScore,
      tmdbRating: tmdbScore,
      rankScore: newRank,
      posterUrl: bestPoster,
      backdropUrl: bestBackdrop,
      year: bestYear,
      plot: bestPlot,
      genres: bestGenres,
      castNames: bestCast,
      director: bestDirector,
      imdbId: meta?.imdbId ?? series.imdbId,
      metadataFetched: true,
    );
  }

  /// Imports or updates an M3U URL, local M3U file, or Xtream Codes playlist,
  /// and optionally fetches & indexes its XMLTV EPG.
  Future<PlaylistSource> addAndSyncPlaylist(
    PlaylistSource source, {
    void Function(ImportProgress progress)? onProgress,
  }) async {
    onProgress?.call(ImportProgress('Guardando configuración de "${source.name}"...'));
    final playlistId = source.id ?? await _db.insertPlaylist(source);
    var saved = source.copyWith(id: playlistId);

    late List<Channel> parsedChannels;
    List<VodItem> parsedVod = const [];
    String? detectedEpgUrl = saved.epgUrl;
    XtreamCredentials? detectedXtream;

    if (saved.type == PlaylistType.m3uUrl) {
      onProgress?.call(const ImportProgress('Descargando lista M3U...'));
      final resp = await http
          .get(
            Uri.parse(saved.urlOrPath),
            headers: {'User-Agent': saved.userAgent},
          )
          .timeout(AppConstants.playlistFetchTimeout);
      if (resp.statusCode != 200) {
        throw Exception('No se pudo descargar la lista M3U (HTTP ${resp.statusCode}).');
      }
      final body = utf8.decode(resp.bodyBytes, allowMalformed: true);
      onProgress?.call(
        const ImportProgress('Analizando TV, Películas y Series en segundo plano...'),
      );
      final parsed = await M3uParser.parseAsync(
        body,
        playlistId: playlistId,
        defaultUserAgent: saved.userAgent,
      );
      parsedChannels = parsed.channels;
      parsedVod = parsed.vodItems;
      if ((detectedEpgUrl == null || detectedEpgUrl.isEmpty) &&
          parsed.detectedEpgUrls.isNotEmpty) {
        detectedEpgUrl = parsed.detectedEpgUrls.first;
      }

      // Auto-detect Xtream Codes credentials embedded in playlist URL or channel stream URLs
      detectedXtream = XtreamClient.detectCredentials(
        playlistUrl: saved.urlOrPath,
        sampleStreamUrls: parsedChannels.map((c) => c.streamUrl),
      );
      if (detectedXtream != null && parsedVod.isEmpty) {
        onProgress?.call(
          const ImportProgress(
            'Servidor Xtream detectado — descargando catálogo de Películas y Series...',
          ),
        );
        parsedVod = await XtreamClient.fetchVodAndSeriesCatalog(
          serverUrl: detectedXtream.serverUrl,
          username: detectedXtream.username,
          password: detectedXtream.password,
          playlistId: playlistId,
          userAgent: saved.userAgent,
        );
      }
      if ((detectedEpgUrl == null || detectedEpgUrl.isEmpty) &&
          detectedXtream != null) {
        final u = Uri.encodeQueryComponent(detectedXtream.username);
        final p = Uri.encodeQueryComponent(detectedXtream.password);
        detectedEpgUrl = '${detectedXtream.serverUrl}/xmltv.php?username=$u&password=$p';
      }
    } else if (saved.type == PlaylistType.m3uFile) {
      onProgress?.call(const ImportProgress('Leyendo archivo M3U local...'));
      final file = File(saved.urlOrPath);
      if (!await file.exists()) {
        throw Exception('El archivo local no existe: ${saved.urlOrPath}');
      }
      final bytes = await file.readAsBytes();
      final body = utf8.decode(bytes, allowMalformed: true);
      onProgress?.call(
        const ImportProgress('Analizando TV, Películas y Series en segundo plano...'),
      );
      final parsed = await M3uParser.parseAsync(
        body,
        playlistId: playlistId,
        defaultUserAgent: saved.userAgent,
      );
      parsedChannels = parsed.channels;
      parsedVod = parsed.vodItems;
      if ((detectedEpgUrl == null || detectedEpgUrl.isEmpty) &&
          parsed.detectedEpgUrls.isNotEmpty) {
        detectedEpgUrl = parsed.detectedEpgUrls.first;
      }

      detectedXtream = XtreamClient.detectCredentials(
        sampleStreamUrls: parsedChannels.map((c) => c.streamUrl),
      );
      if (detectedXtream != null && parsedVod.isEmpty) {
        onProgress?.call(
          const ImportProgress(
            'Servidor Xtream detectado — descargando catálogo de Películas y Series...',
          ),
        );
        parsedVod = await XtreamClient.fetchVodAndSeriesCatalog(
          serverUrl: detectedXtream.serverUrl,
          username: detectedXtream.username,
          password: detectedXtream.password,
          playlistId: playlistId,
          userAgent: saved.userAgent,
        );
      }
    } else {
      onProgress?.call(const ImportProgress('Conectando con servidor Xtream Codes...'));
      final xt = await XtreamClient.fetchLiveChannels(
        serverUrl: saved.urlOrPath,
        username: saved.xtreamUsername ?? '',
        password: saved.xtreamPassword ?? '',
        playlistId: playlistId,
        userAgent: saved.userAgent,
      );
      parsedChannels = xt.channels;
      parsedVod = xt.vodItems;
      detectedXtream = XtreamCredentials(
        serverUrl: saved.urlOrPath,
        username: saved.xtreamUsername ?? '',
        password: saved.xtreamPassword ?? '',
      );
      if (detectedEpgUrl == null || detectedEpgUrl.isEmpty) {
        detectedEpgUrl = xt.epgUrl;
      }
    }

    if (parsedChannels.isEmpty && parsedVod.isEmpty) {
      throw Exception('No se encontraron canales, películas ni series válidas en la lista.');
    }

    onProgress?.call(
      ImportProgress(
        'Indexando ${parsedChannels.length} canales y ${parsedVod.length} Películas/Series...',
        channelsCount: parsedChannels.length,
      ),
    );
    await _db.replacePlaylistChannels(playlistId, parsedChannels);
    await _db.replacePlaylistVodItems(playlistId, parsedVod);

    saved = saved.copyWith(
      epgUrl: detectedEpgUrl,
      xtreamServerUrl: detectedXtream?.serverUrl ?? saved.xtreamServerUrl,
      xtreamUsername: detectedXtream?.username ?? saved.xtreamUsername,
      xtreamPassword: detectedXtream?.password ?? saved.xtreamPassword,
      lastUpdatedMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _db.updatePlaylist(saved);

    if (detectedEpgUrl != null && detectedEpgUrl.isNotEmpty) {
      try {
        await syncEpgUrl(
          detectedEpgUrl,
          userAgent: saved.userAgent,
          offsetMinutes: saved.epgOffsetMinutes,
          onProgress: onProgress,
        );
      } catch (_) {
        // Keep channels usable even if remote EPG temporarily fails
        onProgress?.call(
          ImportProgress(
            'Canales cargados (${parsedChannels.length}). La EPG remota no respondió; puedes actualizarla luego.',
            channelsCount: parsedChannels.length,
          ),
        );
      }
    }

    return saved;
  }

  Future<int> syncEpgUrl(
    String epgUrl, {
    String userAgent = AppConstants.defaultUserAgent,
    int offsetMinutes = 0,
    void Function(ImportProgress progress)? onProgress,
  }) async {
    onProgress?.call(const ImportProgress('Descargando guía EPG XMLTV...'));
    final resp = await http
        .get(Uri.parse(epgUrl), headers: {'User-Agent': userAgent})
        .timeout(AppConstants.epgFetchTimeout);
    if (resp.statusCode != 200) {
      throw Exception('Error descargando EPG (HTTP ${resp.statusCode}).');
    }

    onProgress?.call(
      const ImportProgress('Descomprimiendo y analizando programas EPG...'),
    );
    final parsed = await XmltvParser.parseBytesAsync(
      resp.bodyBytes,
      offsetMinutes: offsetMinutes,
    );

    onProgress?.call(
      ImportProgress(
        'Guardando ${parsed.programs.length} programas en guía local...',
        epgProgramsCount: parsed.programs.length,
      ),
    );
    await _db.replaceEpgData(parsed.programs, parsed.normalizedToChannelId);
    return parsed.programs.length;
  }

  Future<PlaylistSource> installPublicSpanishTestPlaylist({
    void Function(ImportProgress progress)? onProgress,
  }) {
    const source = PlaylistSource(
      name: AppConstants.publicTestPlaylistName,
      type: PlaylistType.m3uUrl,
      urlOrPath: AppConstants.publicTestM3uUrl,
      epgUrl: AppConstants.publicTestEpgUrl,
      userAgent: AppConstants.defaultUserAgent,
    );
    return addAndSyncPlaylist(source, onProgress: onProgress);
  }
}
