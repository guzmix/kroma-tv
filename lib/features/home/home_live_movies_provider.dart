import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/utils/app_log.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../../data/models/channel.dart';
import '../../data/models/vod_item.dart';
import '../../data/repositories/iptv_repository.dart';
import '../../data/services/live_movies_epg_service.dart';
import '../../player/iptv_player_controller.dart';

final liveMoviesEpgServiceProvider = Provider<LiveMoviesEpgService>((ref) {
  return LiveMoviesEpgService();
});

class HomeLiveMoviesState {
  final bool isLoading;
  final List<LiveMovieOnTv> movies;
  final List<Channel> allChannels;
  final DateTime? lastUpdatedUtc;

  const HomeLiveMoviesState({
    this.isLoading = false,
    this.movies = const [],
    this.allChannels = const [],
    this.lastUpdatedUtc,
  });

  HomeLiveMoviesState copyWith({
    bool? isLoading,
    List<LiveMovieOnTv>? movies,
    List<Channel>? allChannels,
    DateTime? lastUpdatedUtc,
  }) {
    return HomeLiveMoviesState(
      isLoading: isLoading ?? this.isLoading,
      movies: movies ?? this.movies,
      allChannels: allChannels ?? this.allChannels,
      lastUpdatedUtc: lastUpdatedUtc ?? this.lastUpdatedUtc,
    );
  }
}

class HomeLiveMoviesNotifier extends Notifier<HomeLiveMoviesState> {
  static const int _vodSearchBatchSize = 3;

  int _loadToken = 0;
  int? _loadedPlaylistId;
  bool _hasLoadedOnce = false;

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

  Future<void> ensureLoaded() async {
    final activePlId = ref.read(kromaControllerProvider).activePlaylistId;
    if (_hasLoadedOnce &&
        _loadedPlaylistId == activePlId &&
        !state.isLoading &&
        state.lastUpdatedUtc != null &&
        DateTime.now().toUtc().difference(state.lastUpdatedUtc!) <
            const Duration(minutes: 3)) {
      return;
    }
    await refresh();
  }

  Future<void> refresh() async {
    final token = ++_loadToken;
    final kromaState = ref.read(kromaControllerProvider);
    final activePlId = kromaState.activePlaylistId;
    final repo = ref.read(iptvRepositoryProvider);
    final service = ref.read(liveMoviesEpgServiceProvider);

    state = state.copyWith(isLoading: state.movies.isEmpty);

    try {
      final channelsFuture = repo.getChannelsForGroup(
        AppConstants.groupAll,
        playlistId: activePlId,
      );
      final nowMapFuture = kromaState.nowPlayingEpg.isNotEmpty
          ? Future.value(kromaState.nowPlayingEpg)
          : repo.getNowPlayingMap();

      final (channels, nowMap) = await (channelsFuture, nowMapFuture).wait;
      if (token != _loadToken) return;

      // Seed local Xtream movies from already-loaded state (zero extra RAM).
      final localSeed = <VodItem>[
        ...kromaState.movieHomeData.topMovies,
        ...kromaState.movieHomeData.continueWatching,
        ...kromaState.visibleMovies,
      ];
      final groupPriorityMap = buildIptvGroupPriorityMap(kromaState.groups);

      final extracted = LiveMoviesEpgService.extractLiveMovies(
        channels: channels,
        nowPlayingEpg: nowMap,
        epgWindowMap: kromaState.epgWindowMap,
        localVodMovies: localSeed,
        groupPriorityMap: groupPriorityMap,
        limit: 12,
      );

      if (token != _loadToken) return;
      _hasLoadedOnce = true;
      _loadedPlaylistId = activePlId;
      // Emit immediately with in-memory seed so Home renders without waiting
      // for SQLite VOD searches or Cinemeta artwork lookups.
      state = state.copyWith(
        isLoading: false,
        movies: extracted,
        allChannels: List<Channel>.unmodifiable(channels),
        lastUpdatedUtc: DateTime.now().toUtc(),
      );

      final needsVodProbe = extracted.any((m) => m.matchedVodMovie == null);
      final needsArt = extracted.any((m) => !m.hasArtwork);
      if (needsVodProbe || needsArt) {
        unawaited(
          _enrichInBackground(
            token: token,
            initial: extracted,
            activePlaylistId: activePlId,
            repo: repo,
            service: service,
          ),
        );
      }
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/home/home_live_movies_provider.dart: refresh failed',
        e,
        st,
      );
      if (token != _loadToken) return;
      state = state.copyWith(isLoading: false);
    }
  }

  Future<void> _enrichInBackground({
    required int token,
    required List<LiveMovieOnTv> initial,
    required int? activePlaylistId,
    required IptvRepository repo,
    required LiveMoviesEpgService service,
  }) async {
    var current = List<LiveMovieOnTv>.of(initial);

    // 1. Batched SQLite VOD lookups for unmatched titles (non-blocking)
    final unmatchedIndices = <int>[
      for (var i = 0; i < current.length; i++)
        if (current[i].matchedVodMovie == null) i,
    ];

    for (var start = 0;
        start < unmatchedIndices.length;
        start += _vodSearchBatchSize) {
      if (token != _loadToken) return;
      final end = (start + _vodSearchBatchSize).clamp(0, unmatchedIndices.length);
      final batch = unmatchedIndices.sublist(start, end);

      final matches = await Future.wait<({int idx, VodItem? match})>(
        batch.map((idx) async {
          final item = current[idx];
          try {
            final hits = await repo.searchVodItems(item.cleanTitle);
            final targetNorm = ChannelNameNormalizer.normalize(item.cleanTitle);
            final exact = hits
                .where(
                  (v) =>
                      v.contentType == MediaContentType.movie &&
                      (activePlaylistId == null ||
                          v.playlistId == activePlaylistId) &&
                      (ChannelNameNormalizer.normalize(v.cleanTitle) ==
                              targetNorm ||
                          v.normalizedTitle == targetNorm),
                )
                .firstOrNull;
            return (idx: idx, match: exact);
          } catch (e, st) {
            AppLog.swallowed(
              'lib/features/home/home_live_movies_provider.dart: vod match failed',
              e,
              st,
            );
            return (idx: idx, match: null);
          }
        }),
      );
      if (token != _loadToken) return;

      var batchChanged = false;
      for (final res in matches) {
        final exact = res.match;
        if (exact == null) continue;
        final item = current[res.idx];
        current[res.idx] = item.copyWith(
          matchedVodMovie: exact,
          posterUrl: exact.posterUrl ?? item.posterUrl,
          backdropUrl: exact.backdropUrl ?? item.backdropUrl,
        );
        batchChanged = true;
      }
      if (batchChanged && token == _loadToken) {
        state = state.copyWith(movies: List<LiveMovieOnTv>.unmodifiable(current));
      }
    }

    if (token != _loadToken) return;

    // 2. Lazily enrich remaining movies without artwork via Cinemeta
    if (current.any((m) => !m.hasArtwork)) {
      try {
        final withArt = await service.enrichMissingArtwork(
          current,
          maxEnrichCount: 12,
        );
        if (token != _loadToken) return;
        var artChanged = false;
        for (var i = 0; i < withArt.length && i < current.length; i++) {
          if (withArt[i].posterUrl != current[i].posterUrl ||
              withArt[i].backdropUrl != current[i].backdropUrl) {
            artChanged = true;
            break;
          }
        }
        if (artChanged) {
          state = state.copyWith(movies: withArt);
        }
      } catch (e, st) {
        AppLog.swallowed(
          'lib/features/home/home_live_movies_provider.dart: art enrich failed',
          e,
          st,
        );
      }
    }
  }
}

final homeLiveMoviesProvider =
    NotifierProvider<HomeLiveMoviesNotifier, HomeLiveMoviesState>(
  HomeLiveMoviesNotifier.new,
);
