import 'dart:async';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/app_log.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../../core/utils/platform_capabilities.dart';
import '../../data/db/app_database.dart';
import '../../data/models/channel.dart';
import '../../data/models/epg_program.dart';
import '../../data/models/vod_item.dart';
import '../../data/repositories/iptv_repository.dart';
import '../../data/services/live_movies_epg_service.dart';
import '../../player/iptv_player_controller.dart';

final liveMoviesEpgServiceProvider = Provider<LiveMoviesEpgService>((ref) {
  return LiveMoviesEpgService();
});

({List<LiveMovieOnTv> movies, Map<String, Channel> preferredByKey})
    _extractHomeLiveMoviesPayload({
  required List<Channel> channels,
  required Map<String, EpgProgram> nowPlayingEpg,
  required Map<String, List<EpgProgram>> epgWindowMap,
  required List<VodItem> localVodMovies,
  required Map<String, int> groupPriorityMap,
  required Set<String> targetKeys,
  required DateTime nowUtc,
  required int limit,
}) {
  final extracted = LiveMoviesEpgService.extractLiveMovies(
    channels: channels,
    nowPlayingEpg: nowPlayingEpg,
    epgWindowMap: epgWindowMap,
    localVodMovies: localVodMovies,
    groupPriorityMap: groupPriorityMap,
    nowUtc: nowUtc,
    limit: limit,
  );
  final preferredByKey = resolvePreferredHomeChannelsByKey(
    targetKeys: targetKeys,
    catalogChannels: channels,
    groupPriorityMap: groupPriorityMap,
  );
  return (movies: extracted, preferredByKey: preferredByKey);
}

Future<({List<LiveMovieOnTv> movies, Map<String, Channel> preferredByKey})>
    _runExtractHomeLiveMoviesIsolate({
  required List<Channel> channels,
  required Map<String, EpgProgram> nowPlayingEpg,
  required Map<String, List<EpgProgram>> epgWindowMap,
  required List<VodItem> localVodMovies,
  required Map<String, int> groupPriorityMap,
  required Set<String> targetKeys,
  required DateTime nowUtc,
  required int limit,
}) {
  return Isolate.run(
    () => _extractHomeLiveMoviesPayload(
      channels: channels,
      nowPlayingEpg: nowPlayingEpg,
      epgWindowMap: epgWindowMap,
      localVodMovies: localVodMovies,
      groupPriorityMap: groupPriorityMap,
      targetKeys: targetKeys,
      nowUtc: nowUtc,
      limit: limit,
    ),
  );
}

class HomeLiveMoviesState {
  final bool isLoading;
  final List<LiveMovieOnTv> movies;

  /// Lightweight resolved preferred channel variants (at most ~30 entries) for
  /// Home's "Tus canales en directo" rail — never retains the full playlist.
  final Map<String, Channel> preferredChannelsByKey;
  final DateTime? lastUpdatedUtc;

  const HomeLiveMoviesState({
    this.isLoading = false,
    this.movies = const [],
    this.preferredChannelsByKey = const {},
    this.lastUpdatedUtc,
  });

  HomeLiveMoviesState copyWith({
    bool? isLoading,
    List<LiveMovieOnTv>? movies,
    Map<String, Channel>? preferredChannelsByKey,
    DateTime? lastUpdatedUtc,
  }) {
    return HomeLiveMoviesState(
      isLoading: isLoading ?? this.isLoading,
      movies: movies ?? this.movies,
      preferredChannelsByKey:
          preferredChannelsByKey ?? this.preferredChannelsByKey,
      lastUpdatedUtc: lastUpdatedUtc ?? this.lastUpdatedUtc,
    );
  }
}

class HomeLiveMoviesNotifier extends Notifier<HomeLiveMoviesState> {
  static const int _maxPreferredHomeKeys = 30;
  static const Duration _enrichAwaitTimeout = Duration(milliseconds: 5500);

  int _loadToken = 0;
  int? _loadedPlaylistId;
  bool _hasLoadedOnce = false;
  Future<void>? _activeRefreshFuture;
  int? _activeRefreshPlaylistId;
  Future<void>? _activeEnrichFuture;

  bool get hasFreshData {
    final activePlId = ref.read(kromaControllerProvider).activePlaylistId;
    return _hasLoadedOnce &&
        _loadedPlaylistId == activePlId &&
        !state.isLoading &&
        state.lastUpdatedUtc != null &&
        DateTime.now().toUtc().difference(state.lastUpdatedUtc!) <
            const Duration(minutes: 3);
  }

  bool get hasInFlightRefresh {
    final activePlId = ref.read(kromaControllerProvider).activePlaylistId;
    return (_activeRefreshFuture != null &&
            _activeRefreshPlaylistId == activePlId) ||
        (_activeEnrichFuture != null && _loadedPlaylistId == activePlId);
  }

  @override
  HomeLiveMoviesState build() {
    ref.listen<int?>(
      kromaControllerProvider.select((s) => s.activePlaylistId),
      (prev, next) {
        if (_hasLoadedOnce && prev != next) {
          unawaited(refresh());
        }
      },
    );
    return const HomeLiveMoviesState();
  }

  Future<void> ensureLoaded({bool awaitEnrichment = false}) async {
    final activePlId = ref.read(kromaControllerProvider).activePlaylistId;
    final inFlightRefresh = _activeRefreshFuture;
    if (inFlightRefresh != null && _activeRefreshPlaylistId == activePlId) {
      await inFlightRefresh;
      if (awaitEnrichment) {
        final inFlightEnrich = _activeEnrichFuture;
        if (inFlightEnrich != null) {
          await inFlightEnrich.timeout(_enrichAwaitTimeout, onTimeout: () {});
        }
      }
      return;
    }
    if (hasFreshData) {
      if (awaitEnrichment) {
        final inFlight = _activeEnrichFuture;
        if (inFlight != null) {
          await inFlight.timeout(_enrichAwaitTimeout, onTimeout: () {});
        }
      }
      return;
    }
    await refresh(awaitEnrichment: awaitEnrichment);
  }

  Future<void> refresh({bool awaitEnrichment = false}) async {
    final token = ++_loadToken;
    final kromaState = ref.read(kromaControllerProvider);
    final activePlId = kromaState.activePlaylistId;
    final repo = ref.read(iptvRepositoryProvider);
    final service = ref.read(liveMoviesEpgServiceProvider);

    final refreshDone = Completer<void>();
    final refreshFuture = refreshDone.future;
    _activeRefreshFuture = refreshFuture;
    _activeRefreshPlaylistId = activePlId;

    void finishRefreshTracking() {
      if (!refreshDone.isCompleted) {
        refreshDone.complete();
      }
      if (identical(_activeRefreshFuture, refreshFuture)) {
        _activeRefreshFuture = null;
        _activeRefreshPlaylistId = null;
      }
    }

    state = state.copyWith(isLoading: state.movies.isEmpty);

    try {
      final nowMap = kromaState.nowPlayingEpg.isNotEmpty
          ? kromaState.nowPlayingEpg
          : await repo.getNowPlayingMap();
      if (token != _loadToken) return;

      final nowUtc = DateTime.now().toUtc();
      final nowMs = nowUtc.millisecondsSinceEpoch;
      final upcomingCutoffMs = nowMs + const Duration(hours: 2).inMilliseconds;

      // Filter EPG maps down to candidate movies first so SQLite only loads
      // matching channels (~50-300) instead of marshaling 25,000+ rows.
      final candidateNowMap = <String, EpgProgram>{};
      final epgKeysForChannels = <String>{};
      for (final entry in nowMap.entries) {
        final prog = entry.value;
        if (!prog.isLiveAtMs(nowMs) ||
            !LiveMoviesEpgService.isCandidateMovieProgram(prog)) {
          continue;
        }
        candidateNowMap[entry.key] = prog;
        epgKeysForChannels.add(entry.key);
        if (prog.epgChannelId.isNotEmpty) {
          epgKeysForChannels.add(prog.epgChannelId);
        }
        if (prog.normalizedChannelKey.isNotEmpty) {
          epgKeysForChannels.add('norm:${prog.normalizedChannelKey}');
        }
      }

      final candidateWindowMap = <String, List<EpgProgram>>{};
      if (kromaState.epgWindowMap.isNotEmpty) {
        for (final entry in kromaState.epgWindowMap.entries) {
          List<EpgProgram>? matching;
          for (final prog in entry.value) {
            final inRange = prog.isLiveAtMs(nowMs) ||
                (prog.startUtcMs > nowMs &&
                    prog.startUtcMs <= upcomingCutoffMs);
            if (!inRange ||
                !LiveMoviesEpgService.isCandidateMovieProgram(prog)) {
              continue;
            }
            (matching ??= <EpgProgram>[]).add(prog);
            if (prog.epgChannelId.isNotEmpty) {
              epgKeysForChannels.add(prog.epgChannelId);
            }
            if (prog.normalizedChannelKey.isNotEmpty) {
              epgKeysForChannels.add('norm:${prog.normalizedChannelKey}');
            }
          }
          if (matching != null) {
            candidateWindowMap[entry.key] = matching;
            epgKeysForChannels.add(entry.key);
          }
        }
      }

      final lookupKeys = AppDatabase.extractEpgLookupKeys(epgKeysForChannels);
      final exactTvgIds = <String>{...lookupKeys.exactTvgIds};
      final normalizedKeys = <String>{...lookupKeys.normalizedKeys};

      // Collect Home's active channel keys (<= 30) so preferred variants across
      // IPTV groups are fetched in the same targeted SQL query.
      final targetKeys = <String>{};
      void collectKeys(List<Channel> source) {
        for (final ch in source) {
          if (ch.isHidden) continue;
          final key = logicalHomeChannelKey(ch);
          if (key.isEmpty) continue;
          targetKeys.add(key);
          normalizedKeys.add(key);
          if (ch.normalizedName.isNotEmpty) {
            normalizedKeys.add(ch.normalizedName);
          }
          final tvg = ch.tvgId?.trim();
          if (tvg != null && tvg.isNotEmpty) {
            exactTvgIds.add(tvg);
          }
          if (targetKeys.length >= _maxPreferredHomeKeys) return;
        }
      }

      collectKeys(kromaState.recentChannels);
      if (targetKeys.length < _maxPreferredHomeKeys) {
        collectKeys(kromaState.visibleChannels);
      }

      final channels = (exactTvgIds.isEmpty && normalizedKeys.isEmpty)
          ? const <Channel>[]
          : await repo.getChannelsMatchingEpgKeys(
              exactTvgIds: exactTvgIds,
              normalizedKeys: normalizedKeys,
              playlistId: activePlId,
            );
      if (token != _loadToken) return;

      // Seed local Xtream movies from already-loaded state (zero extra RAM).
      final localSeed = <VodItem>[
        ...kromaState.movieHomeData.topMovies,
        ...kromaState.movieHomeData.continueWatching,
        ...kromaState.visibleMovies,
      ];
      final isTv = PlatformCapabilities.isAndroidTv;
      final groupPriorityMap = buildIptvGroupPriorityMap(kromaState.groups);
      final limit = isTv ? 8 : 12;
      // Extract a wider candidate pool so higher-rated movies are not truncated
      // before SQLite VOD matching and Cinemeta enrichment.
      final candidateLimit = limit * 2;

      final computed = channels.isEmpty
          ? (
              movies: const <LiveMovieOnTv>[],
              preferredByKey: const <String, Channel>{},
            )
          : await _runExtractHomeLiveMoviesIsolate(
              channels: channels,
              nowPlayingEpg: candidateNowMap,
              epgWindowMap: candidateWindowMap,
              localVodMovies: localSeed,
              groupPriorityMap: groupPriorityMap,
              targetKeys: targetKeys,
              nowUtc: nowUtc,
              limit: candidateLimit,
            );
      if (token != _loadToken) return;

      final extractedPool = computed.movies;
      final preferredByKey = computed.preferredByKey;
      final needsVodProbe = extractedPool.any((m) => m.matchedVodMovie == null);
      final needsArt = extractedPool.any((m) => !m.hasArtwork);

      final strictInitial = LiveMoviesEpgService.curateLiveMovies(
        extractedPool,
        limit: limit,
      );
      final initialMovies =
          (strictInitial.isNotEmpty || (!needsVodProbe && !needsArt))
              ? strictInitial
              : LiveMoviesEpgService.curateLiveMovies(
                  extractedPool,
                  limit: limit,
                  requireArtworkForUnrated: false,
                );

      _hasLoadedOnce = true;
      _loadedPlaylistId = activePlId;
      // Emit immediately with in-memory seed so Home renders without waiting
      // for SQLite VOD lookups or Cinemeta artwork fetches.
      state = state.copyWith(
        isLoading: false,
        movies: initialMovies,
        preferredChannelsByKey: preferredByKey,
        lastUpdatedUtc: DateTime.now().toUtc(),
      );

      Future<void>? enrichFuture;
      if (needsVodProbe || needsArt) {
        enrichFuture = _enrichInBackground(
          token: token,
          initial: extractedPool,
          limit: limit,
          activePlaylistId: activePlId,
          repo: repo,
          service: service,
        );
        _activeEnrichFuture = enrichFuture;
        unawaited(
          enrichFuture.whenComplete(() {
            if (identical(_activeEnrichFuture, enrichFuture)) {
              _activeEnrichFuture = null;
            }
          }),
        );
      }

      // Extraction finished and enrichment (if any) is registered on
      // _activeEnrichFuture; unblock non-enrichment callers before awaiting.
      finishRefreshTracking();

      if (awaitEnrichment && enrichFuture != null) {
        await enrichFuture.timeout(_enrichAwaitTimeout, onTimeout: () {});
      }
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/home/home_live_movies_provider.dart: refresh failed',
        e,
        st,
      );
      if (token != _loadToken) return;
      state = state.copyWith(isLoading: false);
    } finally {
      finishRefreshTracking();
    }
  }

  static bool _moviesListChanged(
    List<LiveMovieOnTv> prev,
    List<LiveMovieOnTv> next,
  ) {
    if (prev.length != next.length) return true;
    for (var i = 0; i < prev.length; i++) {
      final a = prev[i];
      final b = next[i];
      if (a.cleanTitle != b.cleanTitle ||
          a.channel.id != b.channel.id ||
          a.posterUrl != b.posterUrl ||
          a.backdropUrl != b.backdropUrl ||
          a.imdbRating != b.imdbRating ||
          a.matchedVodMovie?.id != b.matchedVodMovie?.id) {
        return true;
      }
    }
    return false;
  }

  Future<void> _enrichInBackground({
    required int token,
    required List<LiveMovieOnTv> initial,
    required int limit,
    required int? activePlaylistId,
    required IptvRepository repo,
    required LiveMoviesEpgService service,
  }) async {
    var current = List<LiveMovieOnTv>.of(initial);
    final isTv = PlatformCapabilities.isAndroidTv;

    // 1. Single indexed batch SQLite lookup hitting idx_vod_type_norm instead
    // of 6-12 individual LIKE '%...%' full-table scans.
    final unmatchedByNorm = <String, List<int>>{};
    for (var i = 0; i < current.length; i++) {
      if (current[i].matchedVodMovie != null) continue;
      final norm = ChannelNameNormalizer.normalize(current[i].cleanTitle);
      if (norm.isEmpty) continue;
      (unmatchedByNorm[norm] ??= <int>[]).add(i);
    }

    if (unmatchedByNorm.isNotEmpty) {
      try {
        final hits = await repo.findMoviesByNormalizedTitles(
          unmatchedByNorm.keys.toList(growable: false),
          playlistId: activePlaylistId,
        );
        if (token != _loadToken) return;

        final hitsByNorm = <String, List<VodItem>>{};
        for (final v in hits) {
          if (v.contentType != MediaContentType.movie) continue;
          if (activePlaylistId != null && v.playlistId != activePlaylistId) {
            continue;
          }
          if (v.normalizedTitle.isNotEmpty) {
            (hitsByNorm[v.normalizedTitle] ??= <VodItem>[]).add(v);
          }
          final cleanNorm = ChannelNameNormalizer.normalize(v.cleanTitle);
          if (cleanNorm.isNotEmpty && cleanNorm != v.normalizedTitle) {
            (hitsByNorm[cleanNorm] ??= <VodItem>[]).add(v);
          }
        }

        var vodChanged = false;
        for (final entry in unmatchedByNorm.entries) {
          final candidates = hitsByNorm[entry.key];
          if (candidates == null || candidates.isEmpty) continue;
          for (final idx in entry.value) {
            final item = current[idx];
            final exact =
                LiveMoviesEpgService.pickBestVodMatch(candidates, item.year);
            if (exact == null) continue;
            current[idx] = item.copyWith(
              matchedVodMovie: exact,
              posterUrl: exact.posterUrl ?? item.posterUrl,
              backdropUrl: exact.backdropUrl ?? item.backdropUrl,
            );
            vodChanged = true;
          }
        }
        if (vodChanged && token == _loadToken) {
          final strict = LiveMoviesEpgService.curateLiveMovies(
            current,
            limit: limit,
          );
          final next = (strict.isNotEmpty || !current.any((m) => !m.hasArtwork))
              ? strict
              : LiveMoviesEpgService.curateLiveMovies(
                  current,
                  limit: limit,
                  requireArtworkForUnrated: false,
                );
          if (_moviesListChanged(state.movies, next)) {
            state = state.copyWith(movies: next);
          }
        }
      } catch (e, st) {
        AppLog.swallowed(
          'lib/features/home/home_live_movies_provider.dart: batch vod match failed',
          e,
          st,
        );
      }
    }

    if (token != _loadToken) return;

    // 2. Lazily enrich remaining movies without artwork (and ratings) via
    // Cinemeta. On Android TV, cap at 6 lookups spaced by 100 ms.
    if (current.any((m) => !m.hasArtwork)) {
      try {
        if (isTv) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          if (token != _loadToken) return;
        }
        final withArt = await service.enrichMissingArtwork(
          current,
          maxEnrichCount: isTv ? 6 : 12,
          delayBetweenLookups:
              isTv ? const Duration(milliseconds: 100) : Duration.zero,
        );
        if (token != _loadToken) return;
        current = List<LiveMovieOnTv>.of(withArt);
      } catch (e, st) {
        AppLog.swallowed(
          'lib/features/home/home_live_movies_provider.dart: art enrich failed',
          e,
          st,
        );
      }
    }

    if (token != _loadToken) return;
    final curatedFinal = LiveMoviesEpgService.curateLiveMovies(
      current,
      limit: limit,
    );
    if (_moviesListChanged(state.movies, curatedFinal)) {
      state = state.copyWith(movies: curatedFinal);
    }
  }
}

final homeLiveMoviesProvider =
    NotifierProvider<HomeLiveMoviesNotifier, HomeLiveMoviesState>(
  HomeLiveMoviesNotifier.new,
);
