import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/constants/app_constants.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../../core/utils/platform_capabilities.dart';
import '../db/app_database.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/epg_update_status.dart';
import '../models/playlist_source.dart';
import '../models/subtitle_settings.dart';
import '../models/vod_audio_subtitle_pref.dart';
import '../models/vod_item.dart';
import '../services/episode_segments_service.dart';
import '../parsers/m3u_parser.dart';
import '../parsers/xmltv_parser.dart';
import '../parsers/xtream_client.dart';
import '../services/epg_http_client.dart';
import '../services/latest_releases_popularity_service.dart';
import '../services/media_metadata_service.dart';
import '../services/vod_taxonomy.dart';
import '../../core/utils/app_log.dart';
import '../../core/utils/epg_channel_matcher.dart';
import '../../core/utils/epg_url_utils.dart';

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
  static final http.Client _sharedHttpClient = http.Client();

  final AppDatabase _db;
  final http.Client? xtreamHttpClient;
  final http.Client? epgHttpClient;
  final Duration xtreamTimeout;
  final Duration xtreamRetryBackoff;
  final int xtreamMaxAttempts;
  final Map<String, Future<List<VodItem>>> _inFlightSeriesEpisodes = {};

  IptvRepository({
    AppDatabase? db,
    this.xtreamHttpClient,
    this.epgHttpClient,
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

  Future<List<Channel>> getChannelsMatchingEpgKeys({
    required Set<String> exactTvgIds,
    required Set<String> normalizedKeys,
    int? playlistId,
  }) =>
      _db.getChannelsMatchingEpgKeys(
        exactTvgIds: exactTvgIds,
        normalizedKeys: normalizedKeys,
        playlistId: playlistId,
      );

  Future<Map<String, EpgProgram>> getNowPlayingMap() => _db.getNowPlayingMap();

  Future<Map<String, List<EpgProgram>>> getEpgWindowMap(
    DateTime fromUtc,
    DateTime toUtc,
  ) =>
      _db.getEpgWindowMap(fromUtc, toUtc);

  Future<Map<String, List<EpgProgram>>> getSportsEpgWindowMap(
    DateTime fromUtc,
    DateTime toUtc,
  ) =>
      _db.getSportsEpgWindowMap(fromUtc, toUtc);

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
  }) async {
    final trimmed = query.trim();
    final directFuture = _db.searchUnified(query, playlistId: playlistId);
    if (trimmed.length < 2) return directFuture;

    final results = await Future.wait<Object>([
      directFuture,
      MediaMetadataService.instance.resolveBilingualSearchAliases(trimmed),
    ]);
    final direct = results[0] as UnifiedSearchResults;
    final bilingual = results[1]
        as ({Set<String> imdbIds, Set<String> normalizedAliases});
    if (bilingual.imdbIds.isEmpty && bilingual.normalizedAliases.isEmpty) {
      return direct;
    }

    final imdbList = bilingual.imdbIds.toList(growable: false);
    final aliasList = bilingual.normalizedAliases.toList(growable: false);
    final extra = await Future.wait<Object>([
      if (imdbList.isNotEmpty)
        _db.findMoviesByImdbIds(imdbList, playlistId: playlistId)
      else
        Future.value(const <VodItem>[]),
      if (aliasList.isNotEmpty)
        _db.findMoviesByAliasTokens(aliasList, playlistId: playlistId, limit: 24)
      else
        Future.value(const <VodItem>[]),
      if (imdbList.isNotEmpty)
        _db.findSeriesByImdbIds(imdbList, playlistId: playlistId)
      else
        Future.value(const <SeriesSummary>[]),
      if (aliasList.isNotEmpty)
        _db.findSeriesByAliasTokens(aliasList, playlistId: playlistId, limit: 24)
      else
        Future.value(const <SeriesSummary>[]),
    ]);

    final mergedMovies = VodTaxonomy.dedupeMoviesBestQuality([
      ...direct.movies,
      ...(extra[0] as List<VodItem>),
      ...(extra[1] as List<VodItem>),
    ]);

    final mergedSeries = <SeriesSummary>[...direct.series];
    final seenSeries = <String>{
      for (final s in direct.series)
        s.normalizedTitle.isNotEmpty
            ? s.normalizedTitle
            : s.seriesName.toLowerCase(),
    };
    for (final s in [
      ...(extra[2] as List<SeriesSummary>),
      ...(extra[3] as List<SeriesSummary>),
    ]) {
      final key = s.normalizedTitle.isNotEmpty
          ? s.normalizedTitle
          : s.seriesName.toLowerCase();
      if (seenSeries.add(key)) {
        mergedSeries.add(s);
      }
    }

    return UnifiedSearchResults(
      liveHits: direct.liveHits,
      movies: mergedMovies.take(40).toList(growable: false),
      series: mergedSeries.take(30).toList(growable: false),
      people: direct.people,
    );
  }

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

  Future<EpgUpdateStatus> getEpgUpdateStatus() => _db.getEpgUpdateStatus();

  Future<void> saveEpgUpdateStatus(EpgUpdateStatus status) =>
      _db.saveEpgUpdateStatus(status);

  Future<List<Channel>> getAllLiveChannels({int? playlistId}) =>
      _db.getAllLiveChannels(playlistId: playlistId);

  Future<void> updatePlaylistEpgUrl(PlaylistSource source, String? epgUrl) async {
    final saved = source.copyWith(epgUrl: epgUrl);
    await _db.updatePlaylist(saved);
  }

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

  Future<VodHomeData> getVodHomeDataLite(
    MediaContentType type, {
    int? playlistId,
  }) =>
      _db.getVodHomeDataLite(type, playlistId: playlistId);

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
  }) async {
    final directFuture = _db.queryUnifiedMovies(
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

    final trimmedQ = searchQuery?.trim() ?? '';
    if (trimmedQ.length < 2) {
      return directFuture;
    }

    final results = await Future.wait<Object>([
      directFuture,
      MediaMetadataService.instance.resolveBilingualSearchAliases(
        trimmedQ,
        type: MediaContentType.movie,
      ),
    ]);
    final direct = results[0] as List<VodItem>;
    final bilingual = results[1]
        as ({Set<String> imdbIds, Set<String> normalizedAliases});
    if (bilingual.imdbIds.isEmpty && bilingual.normalizedAliases.isEmpty) {
      return direct;
    }

    final extraBatches = await Future.wait<List<VodItem>>([
      if (bilingual.imdbIds.isNotEmpty)
        _db.findMoviesByImdbIds(
          bilingual.imdbIds.toList(growable: false),
          playlistId: playlistId,
        ),
      if (bilingual.normalizedAliases.isNotEmpty)
        _db.findMoviesByAliasTokens(
          bilingual.normalizedAliases.toList(growable: false),
          playlistId: playlistId,
        ),
    ]);

    final merged = <VodItem>[...direct];
    final decade = (decadeId != null && decadeId.isNotEmpty)
        ? VodTaxonomy.decades.where((x) => x.$1 == decadeId).firstOrNull
        : null;
    for (final batch in extraBatches) {
      for (final item in batch) {
        if (onlyFavorites && !item.isFavorite) continue;
        if (platform != null &&
            platform.isNotEmpty &&
            item.platform != platform) {
          continue;
        }
        if (genre != null &&
            genre.isNotEmpty &&
            item.canonicalGenre != genre) {
          continue;
        }
        if (decade != null &&
            (item.year == null ||
                item.year! < decade.$3 ||
                item.year! > decade.$4)) {
          continue;
        }
        if (person != null &&
            person.trim().isNotEmpty &&
            !VodTaxonomy.matchesPerson(item.castNames, person) &&
            !VodTaxonomy.matchesPerson(item.director, person)) {
          continue;
        }
        merged.add(item);
      }
    }

    final deduped = VodTaxonomy.dedupeMoviesBestQuality(merged);
    return deduped.length > limit ? deduped.sublist(0, limit) : deduped;
  }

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
  }) async {
    final directFuture = _db.queryUnifiedSeries(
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

    final trimmedQ = searchQuery?.trim() ?? '';
    if (trimmedQ.length < 2) {
      return directFuture;
    }

    final results = await Future.wait<Object>([
      directFuture,
      MediaMetadataService.instance.resolveBilingualSearchAliases(
        trimmedQ,
        type: MediaContentType.series,
      ),
    ]);
    final direct = results[0] as List<SeriesSummary>;
    final bilingual = results[1]
        as ({Set<String> imdbIds, Set<String> normalizedAliases});
    if (bilingual.imdbIds.isEmpty && bilingual.normalizedAliases.isEmpty) {
      return direct;
    }

    final extraBatches = await Future.wait<List<SeriesSummary>>([
      if (bilingual.imdbIds.isNotEmpty)
        _db.findSeriesByImdbIds(
          bilingual.imdbIds.toList(growable: false),
          playlistId: playlistId,
        ),
      if (bilingual.normalizedAliases.isNotEmpty)
        _db.findSeriesByAliasTokens(
          bilingual.normalizedAliases.toList(growable: false),
          playlistId: playlistId,
        ),
    ]);

    final merged = <SeriesSummary>[...direct];
    final seen = <String>{
      for (final s in direct)
        s.normalizedTitle.isNotEmpty
            ? s.normalizedTitle
            : s.seriesName.toLowerCase(),
    };
    final decade = (decadeId != null && decadeId.isNotEmpty)
        ? VodTaxonomy.decades.where((x) => x.$1 == decadeId).firstOrNull
        : null;
    for (final batch in extraBatches) {
      for (final s in batch) {
        if (onlyFavorites && !s.isFavorite) continue;
        if (platform != null &&
            platform.isNotEmpty &&
            s.platform != platform) {
          continue;
        }
        if (genre != null && genre.isNotEmpty && s.canonicalGenre != genre) {
          continue;
        }
        if (decade != null &&
            (s.year == null ||
                s.year! < decade.$3 ||
                s.year! > decade.$4)) {
          continue;
        }
        if (person != null &&
            person.trim().isNotEmpty &&
            !VodTaxonomy.matchesPerson(s.castNames, person) &&
            !VodTaxonomy.matchesPerson(s.director, person)) {
          continue;
        }
        final key = s.normalizedTitle.isNotEmpty
            ? s.normalizedTitle
            : s.seriesName.toLowerCase();
        if (seen.add(key)) {
          merged.add(s);
          if (merged.length >= limit) break;
        }
      }
    }
    return merged;
  }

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

    final flightKey = '${preferredPlaylistId ?? 0}|${cleanName.toLowerCase()}';
    final inFlight = _inFlightSeriesEpisodes[flightKey];
    if (inFlight != null) return inFlight;

    final future = _fetchAndCacheSeriesEpisodes(
      cleanName,
      preferredPlaylistId: preferredPlaylistId,
      seriesSummary: seriesSummary,
    );
    _inFlightSeriesEpisodes[flightKey] = future;
    try {
      return await future;
    } finally {
      _inFlightSeriesEpisodes.remove(flightKey);
    }
  }

  Future<List<VodItem>> _fetchAndCacheSeriesEpisodes(
    String cleanName, {
    int? preferredPlaylistId,
    SeriesSummary? seriesSummary,
  }) async {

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
    final attemptedEndpointKeys = <String>{};

    for (final ref in candidates) {
      var pl = playlistsById[ref.playlistId];
      if (pl == null || !pl.hasXtreamCredentials) {
        pl = singleXtreamFallback;
      }
      if (pl == null || pl.id == null || !pl.hasXtreamCredentials) continue;
      if (!attemptedPlIds.add(pl.id!)) continue;
      final endpointKey =
          '${pl.xtreamServerUrl!.trim().toLowerCase()}|${pl.xtreamUsername!.trim().toLowerCase()}';
      if (!attemptedEndpointKeys.add(endpointKey)) continue;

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

  Future<List<VodItem>> searchVodItems(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final direct = await _db.searchVodItems(trimmed);
    if (trimmed.length < 2) {
      return VodTaxonomy.dedupeMoviesBestQuality(direct);
    }

    final bilingual =
        await MediaMetadataService.instance.resolveBilingualSearchAliases(
      trimmed,
    );
    if (bilingual.imdbIds.isEmpty && bilingual.normalizedAliases.isEmpty) {
      return VodTaxonomy.dedupeMoviesBestQuality(direct);
    }

    final extraMovies = await Future.wait<List<VodItem>>([
      if (bilingual.imdbIds.isNotEmpty)
        _db.findMoviesByImdbIds(bilingual.imdbIds.toList(growable: false)),
      if (bilingual.normalizedAliases.isNotEmpty)
        _db.findMoviesByAliasTokens(
          bilingual.normalizedAliases.toList(growable: false),
          limit: 20,
        ),
    ]);

    final merged = <VodItem>[
      ...direct,
      for (final batch in extraMovies) ...batch,
    ];
    return VodTaxonomy.dedupeMoviesBestQuality(merged);
  }

  Future<List<VodItem>> findMoviesByNormalizedTitles(
    List<String> normalizedTitles, {
    int? playlistId,
  }) =>
      _db.findMoviesByNormalizedTitles(
        normalizedTitles,
        playlistId: playlistId,
      );

  Future<List<SeriesSummary>> findSeriesByNormalizedTitles(
    List<String> normalizedTitles, {
    int? playlistId,
  }) =>
      _db.findSeriesByNormalizedTitles(
        normalizedTitles,
        playlistId: playlistId,
      );

  Future<List<VodItem>> resolvePopularLatestMovies(
    List<PopularReleaseEntry> popular, {
    int? playlistId,
    List<VodItem> fallbackPool = const [],
    DateTime? now,
  }) =>
      _db.resolvePopularLatestMovies(
        popular,
        playlistId: playlistId,
        fallbackPool: fallbackPool,
        now: now,
      );

  Future<List<SeriesSummary>> resolvePopularLatestSeries(
    List<PopularReleaseEntry> popular, {
    int? playlistId,
    List<SeriesSummary> fallbackPool = const [],
    DateTime? now,
  }) =>
      _db.resolvePopularLatestSeries(
        popular,
        playlistId: playlistId,
        fallbackPool: fallbackPool,
        now: now,
      );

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
    final seen = <String>{};
    final out = <String>[];
    void addFrom(String? raw) {
      if (raw == null || raw.isEmpty || out.length >= limit) return;
      for (final entry in VodTaxonomy.parsePeopleWithKeys(raw, limit: limit)) {
        if (entry.key.isEmpty || !seen.add(entry.key)) continue;
        out.add(entry.display);
        if (out.length >= limit) break;
      }
    }

    addFrom(primary);
    addFrom(secondary);
    return out.isEmpty ? null : out.join(', ');
  }

  /// Fast, lightweight background credits hydrator: fetches cast & director via
  /// external Cinemeta/IMDb metadata ONLY (never calls the IPTV provider's
  /// `player_api.php`, preventing provider rate-limits / temporary HTTP 404 bans).
  Future<bool> hydrateMovieCreditsFast(
    VodItem item, {
    Map<int, PlaylistSource>? playlistMap,
  }) async {
    if (item.id == null) return false;
    final missingCast = item.castNames == null || item.castNames!.trim().isEmpty;
    final missingDir = item.director == null || item.director!.trim().isEmpty;
    if (!missingCast && !missingDir) return false;

    final meta = await MediaMetadataService.instance.fetchMetadata(
      type: MediaContentType.movie,
      title: item.cleanTitle,
      year: item.year,
      existingTmdbRating: item.tmdbRating ?? item.rating,
      includeLetterboxd: false,
    );
    if (meta == null) return false;

    final bestCast = _mergePeopleStrings(item.castNames, meta.castNames);
    final bestDirector = _mergePeopleStrings(
      item.director,
      meta.director,
      limit: 4,
    );
    final foundCredits = (bestCast != null && bestCast.isNotEmpty) ||
        (bestDirector != null && bestDirector.isNotEmpty);

    final bestPlot = (item.plot != null && item.plot!.trim().isNotEmpty)
        ? item.plot
        : meta.plot;
    final bestGenres = (item.genres != null && item.genres!.isNotEmpty)
        ? item.genres
        : meta.genres;
    final bestBackdrop = item.backdropUrl ?? meta.backdropUrl;
    final bestYear = item.year ?? meta.year;
    final canonicalGenre = item.canonicalGenre != 'Otros'
        ? item.canonicalGenre
        : VodTaxonomy.extractCanonicalGenre(item.groupName, apiGenres: bestGenres);

    await _db.updateVodMetadata(
      vodId: item.id!,
      rating: meta.compositeRating ?? item.rating,
      ratingSource: meta.ratingSource ?? item.ratingSource,
      imdbRating: meta.imdbRating ?? item.imdbRating,
      tmdbRating: item.tmdbRating,
      backdropUrl: bestBackdrop,
      year: bestYear,
      plot: bestPlot,
      genres: bestGenres,
      canonicalGenre: canonicalGenre,
      castNames: bestCast,
      director: bestDirector,
      runtime: meta.runtime ?? item.runtime,
      imdbId: meta.imdbId,
    );
    return foundCredits;
  }

  /// Lazily enriches a movie with multi-source ratings (IMDb + Letterboxd + TMDB) + plot/backdrop
  /// using external metadata services only (zero `player_api.php` calls to the IPTV provider).
  Future<VodItem> enrichMovie(VodItem item, {bool fetchDetailPlot = false}) async {
    if (item.id == null) return item;
    final missingCast = item.castNames == null || item.castNames!.trim().isEmpty;
    final missingDirector = item.director == null || item.director!.trim().isEmpty;
    final missingPlot = item.plot == null || item.plot!.trim().isEmpty;
    final needsSpanishPlot = !missingPlot &&
        !MediaMetadataService.looksLikeSpanish(item.plot);
    final needsSpanishGenres =
        MediaMetadataService.hasEnglishGenres(item.genres);

    if (item.metadataFetched &&
        !needsSpanishPlot &&
        !needsSpanishGenres &&
        (!fetchDetailPlot || (!missingPlot && !missingCast && !missingDirector))) {
      return item;
    }

    final tmdbScore = item.tmdbRating ?? item.rating;
    final needsRemoteMeta = !item.metadataFetched ||
        (fetchDetailPlot && (missingPlot || missingCast || missingDirector));
    final meta = needsRemoteMeta
        ? await MediaMetadataService.instance.fetchMetadata(
            type: MediaContentType.movie,
            title: item.cleanTitle,
            year: item.year,
            existingTmdbRating: tmdbScore,
            includeLetterboxd: fetchDetailPlot || !PlatformCapabilities.isAndroid,
          )
        : null;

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

    final rawPlot = (item.plot != null && item.plot!.trim().isNotEmpty)
        ? item.plot
        : meta?.plot;
    final bestPlot = await MediaMetadataService.instance.ensureSpanishText(
      rawPlot,
      type: MediaContentType.movie,
      title: item.cleanTitle,
      year: item.year ?? meta?.year,
      imdbId: meta?.imdbId ?? item.imdbId,
    );
    final rawGenres = (item.genres != null && item.genres!.isNotEmpty)
        ? item.genres
        : meta?.genres;
    final bestGenres = MediaMetadataService.localizeGenresToSpanish(rawGenres);
    final bestCast = _mergePeopleStrings(meta?.castNames, item.castNames);
    final bestDirector = _mergePeopleStrings(
      meta?.director,
      item.director,
      limit: 4,
    );
    final bestRuntime = meta?.runtime ?? item.runtime;
    final bestBackdrop = meta?.backdropUrl ?? item.backdropUrl;
    final bestPoster = (item.posterUrl != null && item.posterUrl!.startsWith('http'))
        ? item.posterUrl
        : (meta?.posterUrl ?? item.posterUrl);
    final bestYear = item.year ?? meta?.year;
    final canonicalGenre = item.canonicalGenre != 'Otros'
        ? item.canonicalGenre
        : VodTaxonomy.extractCanonicalGenre(item.groupName, apiGenres: bestGenres);

    final newRank = VodTaxonomy.computeRankScore(
      cleanTitle: item.cleanTitle,
      normalizedTitle: item.normalizedTitle,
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
    final missingPlot = series.plot == null || series.plot!.trim().isEmpty;
    final needsSpanishPlot = !missingPlot &&
        !MediaMetadataService.looksLikeSpanish(series.plot);
    final needsSpanishGenres =
        MediaMetadataService.hasEnglishGenres(series.genres);
    if (series.metadataFetched &&
        !needsSpanishPlot &&
        !needsSpanishGenres &&
        (!fetchCastIfMissing || !missingCast)) {
      return series;
    }
    final tmdbScore = series.tmdbRating ?? series.rating;
    final needsRemoteMeta =
        !series.metadataFetched || (fetchCastIfMissing && missingCast);
    final meta = needsRemoteMeta
        ? await MediaMetadataService.instance.fetchMetadata(
            type: MediaContentType.series,
            title: series.seriesName,
            year: series.year,
            existingTmdbRating: tmdbScore,
            includeLetterboxd: false,
          )
        : null;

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
    final rawPlot = (series.plot != null && series.plot!.trim().isNotEmpty)
        ? series.plot
        : (meta?.plot ?? series.plot);
    final bestPlot = await MediaMetadataService.instance.ensureSpanishText(
      rawPlot,
      type: MediaContentType.series,
      title: series.seriesName,
      year: series.year ?? meta?.year,
      imdbId: meta?.imdbId ?? series.imdbId,
    );
    final rawGenres = (series.genres != null && series.genres!.isNotEmpty)
        ? series.genres
        : (meta?.genres ?? series.genres);
    final bestGenres = MediaMetadataService.localizeGenresToSpanish(rawGenres);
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
      normalizedTitle: series.normalizedTitle,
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

  /// Translates non-Spanish episode synopses into Spanish and persists them in
  /// SQLite so subsequent openings load in Spanish instantly.
  Future<List<VodItem>> localizeEpisodesToSpanish(
    List<VodItem> episodes, {
    int maxToTranslate = 16,
  }) async {
    final result = List<VodItem>.from(episodes);
    final pendingIndices = <int>[];
    for (var i = 0; i < result.length; i++) {
      final p = result[i].plot?.trim() ?? '';
      if (p.isNotEmpty && !MediaMetadataService.looksLikeSpanish(p)) {
        pendingIndices.add(i);
        if (pendingIndices.length >= maxToTranslate) break;
      }
    }
    if (pendingIndices.isEmpty) return result;

    final uniqueTexts = <String>{
      for (final idx in pendingIndices) result[idx].plot!.trim(),
    };
    final translations = <String, String>{};
    for (final text in uniqueTexts) {
      final translated =
          await MediaMetadataService.instance.ensureSpanishText(text);
      if (translated != null &&
          translated.trim().isNotEmpty &&
          translated.trim() != text) {
        translations[text] = translated.trim();
      }
    }
    if (translations.isEmpty) return result;

    for (var i = 0; i < result.length; i++) {
      final p = result[i].plot?.trim() ?? '';
      final es = translations[p];
      if (es == null) continue;
      result[i] = result[i].copyWith(plot: es);
      if (result[i].id != null) {
        await _db.updateVodPlot(vodId: result[i].id!, plot: es);
      }
    }
    return result;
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
      final downloader = EpgHttpClient(
        client: epgHttpClient ?? _sharedHttpClient,
        timeout: AppConstants.playlistFetchTimeout,
      );
      final downloaded = await downloader.download(
        saved.urlOrPath,
        userAgent: saved.userAgent,
      );
      onProgress?.call(
        const ImportProgress('Analizando TV, Películas y Series en segundo plano...'),
      );
      final parsed = await M3uParser.parseBytesAsync(
        downloaded.bytes,
        playlistId: playlistId,
        defaultUserAgent: saved.userAgent,
      );
      parsedChannels = parsed.channels;
      parsedVod = parsed.vodItems;
      if ((detectedEpgUrl == null || detectedEpgUrl.isEmpty) &&
          parsed.detectedEpgUrls.isNotEmpty) {
        detectedEpgUrl = EpgUrlUtils.joinUrls(parsed.detectedEpgUrls);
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
      onProgress?.call(
        const ImportProgress('Analizando TV, Películas y Series en segundo plano...'),
      );
      final parsed = await M3uParser.parseBytesAsync(
        bytes,
        playlistId: playlistId,
        defaultUserAgent: saved.userAgent,
      );
      parsedChannels = parsed.channels;
      parsedVod = parsed.vodItems;
      if ((detectedEpgUrl == null || detectedEpgUrl.isEmpty) &&
          parsed.detectedEpgUrls.isNotEmpty) {
        detectedEpgUrl = EpgUrlUtils.joinUrls(parsed.detectedEpgUrls);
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
          playlistId: playlistId,
          onProgress: onProgress,
        );
      } catch (e, st) {
        AppLog.swallowed('Remote EPG sync failed after playlist import', e, st);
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
    int? playlistId,
    void Function(ImportProgress progress)? onProgress,
  }) {
    return syncEpgUrls(
      EpgUrlUtils.splitUrls(epgUrl),
      userAgent: userAgent,
      offsetMinutes: offsetMinutes,
      playlistId: playlistId,
      onProgress: onProgress,
    );
  }

  Future<int> syncEpgUrls(
    List<String> epgUrls, {
    String userAgent = AppConstants.defaultUserAgent,
    int offsetMinutes = 0,
    int? playlistId,
    void Function(ImportProgress progress)? onProgress,
  }) async {
    final urls = <String>[];
    EpgUrlUtils.addAll(urls, epgUrls.expand(EpgUrlUtils.splitUrls));
    if (urls.isEmpty) {
      throw Exception('No hay ninguna URL XMLTV válida para actualizar.');
    }

    // Keep programmes for every loaded playlist so a single-list refresh
    // cannot wipe EPG rows that other lists still need.
    final channels = await _db.getAllLiveChannels();
    final hints = channels
        .map(
          (c) => EpgPlaylistChannelHint(
            tvgId: c.tvgId,
            displayName: c.name,
          ),
        )
        .toList(growable: false);

    final downloader = EpgHttpClient(
      client: epgHttpClient ?? _sharedHttpClient,
      timeout: AppConstants.epgFetchTimeout,
    );

    final mergedPrograms = <EpgProgram>[];
    final mergedAliases = <String, String>{};
    Object? lastError;
    var successCount = 0;

    final tempFiles = <File>[];
    try {
      for (var i = 0; i < urls.length; i++) {
        final url = urls[i];
        onProgress?.call(
          ImportProgress(
            urls.length == 1
                ? 'Descargando guía EPG XMLTV...'
                : 'Descargando guía EPG XMLTV (${i + 1}/${urls.length})...',
          ),
        );
        File? tempFile;
        try {
          final downloaded = await downloader.downloadToTempFile(
            url,
            userAgent: userAgent,
          );
          tempFile = downloaded.file;
          tempFiles.add(tempFile);
          onProgress?.call(
            const ImportProgress('Descomprimiendo y analizando programas EPG...'),
          );
          final parsed = await XmltvParser.parseFileAsync(
            tempFile.path,
            offsetMinutes: offsetMinutes,
            playlistChannels: hints.isEmpty ? null : hints,
          );
          if (!parsed.sawTvRoot) {
            throw Exception(
              'La respuesta EPG no es XMLTV válido (falta el elemento raíz <tv>).',
            );
          }
          if (parsed.programs.isEmpty) {
            throw Exception(
              'La guía EPG no contiene programas válidos en la ventana actual.',
            );
          }
          mergedPrograms.addAll(parsed.programs);
          parsed.normalizedToChannelId.forEach((key, value) {
            mergedAliases.putIfAbsent(key, () => value);
          });
          successCount++;
        } catch (e, st) {
          lastError = e;
          AppLog.swallowed('EPG download/parse failed for $url', e, st);
        } finally {
          if (tempFile != null) {
            try {
              if (await tempFile.exists()) {
                await tempFile.delete();
              }
            } catch (e, st) {
              AppLog.swallowed('Failed to delete EPG temp file', e, st);
            }
            tempFiles.remove(tempFile);
          }
        }
      }

      if (successCount < urls.length) {
        final message = lastError?.toString().replaceFirst('Exception: ', '') ??
            'No se pudo actualizar la guía EPG.';
        final prefix = successCount == 0
            ? message
            : 'Actualización EPG parcial ($successCount/${urls.length}): $message';
        await _db.saveEpgUpdateStatus(
          EpgUpdateStatus(
            lastUpdatedMs: DateTime.now().millisecondsSinceEpoch,
            success: false,
            summary: prefix,
            errorMessage: message,
            urlCount: urls.length,
          ),
        );
        throw Exception(prefix);
      }

      if (mergedPrograms.isEmpty) {
        const message =
            'La guía EPG no contiene programas válidos en la ventana actual.';
        await _db.saveEpgUpdateStatus(
          EpgUpdateStatus(
            lastUpdatedMs: DateTime.now().millisecondsSinceEpoch,
            success: false,
            summary: message,
            errorMessage: message,
            urlCount: urls.length,
          ),
        );
        throw Exception(message);
      }

      onProgress?.call(
        ImportProgress(
          'Guardando ${mergedPrograms.length} programas en guía local...',
          epgProgramsCount: mergedPrograms.length,
        ),
      );
      await _db.replaceEpgData(mergedPrograms, mergedAliases);
      final summary =
          '${mergedPrograms.length} programas · ${channels.length} canales · $successCount/${urls.length} fuentes';
      await _db.saveEpgUpdateStatus(
        EpgUpdateStatus(
          lastUpdatedMs: DateTime.now().millisecondsSinceEpoch,
          success: true,
          summary: summary,
          programCount: mergedPrograms.length,
          urlCount: urls.length,
        ),
      );
      return mergedPrograms.length;
    } catch (e, st) {
      final message = e.toString().replaceFirst('Exception: ', '');
      if (successCount < urls.length) rethrow;
      AppLog.swallowed('EPG SQLite persist failed', e, st);
      await _db.saveEpgUpdateStatus(
        EpgUpdateStatus(
          lastUpdatedMs: DateTime.now().millisecondsSinceEpoch,
          success: false,
          summary: message,
          errorMessage: message,
          urlCount: urls.length,
        ),
      );
      rethrow;
    } finally {
      for (final file in tempFiles) {
        try {
          if (await file.exists()) await file.delete();
        } catch (e, st) {
          AppLog.swallowed('Failed to delete leftover EPG temp file', e, st);
        }
      }
    }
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
