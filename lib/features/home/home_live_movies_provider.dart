import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/utils/app_log.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/live_movies_epg_service.dart';
import '../../player/iptv_player_controller.dart';

final liveMoviesEpgServiceProvider = Provider<LiveMoviesEpgService>((ref) {
  return LiveMoviesEpgService();
});

class HomeLiveMoviesState {
  final bool isLoading;
  final List<LiveMovieOnTv> movies;
  final DateTime? lastUpdatedUtc;

  const HomeLiveMoviesState({
    this.isLoading = false,
    this.movies = const [],
    this.lastUpdatedUtc,
  });

  HomeLiveMoviesState copyWith({
    bool? isLoading,
    List<LiveMovieOnTv>? movies,
    DateTime? lastUpdatedUtc,
  }) {
    return HomeLiveMoviesState(
      isLoading: isLoading ?? this.isLoading,
      movies: movies ?? this.movies,
      lastUpdatedUtc: lastUpdatedUtc ?? this.lastUpdatedUtc,
    );
  }
}

class HomeLiveMoviesNotifier extends Notifier<HomeLiveMoviesState> {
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

    state = state.copyWith(isLoading: true);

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

      var extracted = LiveMoviesEpgService.extractLiveMovies(
        channels: channels,
        nowPlayingEpg: nowMap,
        epgWindowMap: kromaState.epgWindowMap,
        localVodMovies: localSeed,
        limit: 12,
      );

      // For any extracted TV movie not yet matched in memory, probe local
      // Xtream catalog via indexed searchVodItems (at most 12 lightweight lookups).
      if (extracted.any((m) => m.matchedVodMovie == null)) {
        final enrichedWithDb = List<LiveMovieOnTv>.of(extracted);
        for (var i = 0; i < enrichedWithDb.length; i++) {
          final item = enrichedWithDb[i];
          if (item.matchedVodMovie != null) continue;
          try {
            final hits = await repo.searchVodItems(item.cleanTitle);
            if (token != _loadToken) return;
            final targetNorm = ChannelNameNormalizer.normalize(item.cleanTitle);
            final exact = hits
                .where(
                  (v) =>
                      v.contentType == MediaContentType.movie &&
                      (activePlId == null || v.playlistId == activePlId) &&
                      (ChannelNameNormalizer.normalize(v.cleanTitle) ==
                              targetNorm ||
                          v.normalizedTitle == targetNorm),
                )
                .firstOrNull;
            if (exact != null) {
              enrichedWithDb[i] = item.copyWith(
                matchedVodMovie: exact,
                posterUrl: exact.posterUrl ?? item.posterUrl,
                backdropUrl: exact.backdropUrl ?? item.backdropUrl,
              );
            }
          } catch (e, st) {
            AppLog.swallowed(
              'lib/features/home/home_live_movies_provider.dart: vod match failed',
              e,
              st,
            );
          }
        }
        extracted = List<LiveMovieOnTv>.unmodifiable(enrichedWithDb);
      }

      if (token != _loadToken) return;
      _hasLoadedOnce = true;
      _loadedPlaylistId = activePlId;
      state = state.copyWith(
        isLoading: false,
        movies: extracted,
        lastUpdatedUtc: DateTime.now().toUtc(),
      );

      // Lazily enrich remaining movies without poster/backdrop via Cinemeta
      // (cached in memory; never blocks initial Home render).
      if (extracted.any((m) => !m.hasArtwork)) {
        unawaited(() async {
          try {
            final withArt = await service.enrichMissingArtwork(
              extracted,
              maxEnrichCount: 12,
            );
            if (token != _loadToken) return;
            state = state.copyWith(movies: withArt);
          } catch (e, st) {
            AppLog.swallowed(
              'lib/features/home/home_live_movies_provider.dart: art enrich failed',
              e,
              st,
            );
          }
        }());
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
}

final homeLiveMoviesProvider =
    NotifierProvider<HomeLiveMoviesNotifier, HomeLiveMoviesState>(
  HomeLiveMoviesNotifier.new,
);
