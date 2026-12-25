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

      final computed = channels.isEmpty
          ? (
              movies: const <LiveMovieOnTv>[],
              preferredByKey: const <String, Channel>{},
            )
          : await Isolate.run(
              () => _extractHomeLiveMoviesPayload(
                channels: channels,
                nowPlayingEpg: candidateNowMap,
                epgWindowMap: candidateWindowMap,
                localVodMovies: localSeed,
                groupPriorityMap: groupPriorityMap,
                targetKeys: targetKeys,
                nowUtc: nowUtc,
                limit: limit,
              ),
            );
      if (token != _loadToken) return;

      final extracted = computed.movies;
      final preferredByKey = computed.preferredByKey;

      _hasLoadedOnce = true;
      _loadedPlaylistId = activePlId;
      // Emit immediately with in-memory seed so Home renders without waiting
      // for SQLite VOD lookups or Cinemeta artwork fetches.
      state = state.copyWith(
        isLoading: false,
        movies: extracted,
        preferredChannelsByKey: preferredByKey,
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
    final current = List<LiveMovieOnTv>.of(initial);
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
          state =
              state.copyWith(movies: List<LiveMovieOnTv>.unmodifiable(current));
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

    // 2. Lazily enrich remaining movies without artwork via Cinemeta.
    // On Android TV, cap at 4 lookups spaced by 100 ms to avoid network/UI spikes.
    if (current.any((m) => !m.hasArtwork)) {
      try {
        if (isTv) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          if (token != _loadToken) return;
        }
        final withArt = await service.enrichMissingArtwork(
          current,
          maxEnrichCount: isTv ? 4 : 12,
          delayBetweenLookups:
              isTv ? const Duration(milliseconds: 100) : Duration.zero,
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
