import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../data/db/app_database.dart';
import '../../data/models/channel.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/vod_taxonomy.dart';
import '../../player/iptv_player_controller.dart';
import 'mobile_theme.dart';
import '../../core/utils/app_log.dart';

export 'mobile_vod_detail.dart';

// ============================================================================
// MOVIES TAB
// ============================================================================

class MobileMoviesTab extends ConsumerWidget {
  final VoidCallback onOpenSearch;
  final ValueChanged<VodItem> onSelectMovie;

  const MobileMoviesTab({
    super.key,
    required this.onOpenSearch,
    required this.onSelectMovie,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slice = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          movieHomeData: s.movieHomeData,
          visibleMovies: s.visibleMovies,
          moviesTotalCount: s.moviesTotalCount,
          movieSortMode: s.movieSortMode,
          moviePlatformFilter: s.moviePlatformFilter,
          movieGenreFilter: s.movieGenreFilter,
          isLoadingMovies: s.isLoadingMovies,
        ),
      ),
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);

    final platforms = slice.movieHomeData.platformCounts.entries
        .where((e) => e.value > 0 && e.key != 'Otros')
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final genres = slice.movieHomeData.genreCards
        .map((g) => g.genre)
        .where((g) => g.isNotEmpty && g != 'Otros')
        .toList();

    final movies = slice.visibleMovies;
    final hasActiveFilters =
        slice.moviePlatformFilter != null || slice.movieGenreFilter != null;
    final latestMovies = slice.movieHomeData.latestQualityMovies;
    final showLatestShelf = !hasActiveFilters && latestMovies.isNotEmpty;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _VodTabHeader(
            title: 'Películas',
            totalCount: slice.moviesTotalCount,
            sortMode: slice.movieSortMode,
            onSortChanged: ctrl.setMovieSortMode,
            onOpenSearch: onOpenSearch,
          ),
          if (platforms.isNotEmpty || genres.isNotEmpty)
            _VodFilterBar(
              platforms: platforms.map((e) => e.key).toList(),
              selectedPlatform: slice.moviePlatformFilter,
              onSelectPlatform: (p) => ctrl.updateMovieExplorerFilters(
                platform: p,
                clearPlatform: p == null,
              ),
              genres: genres,
              selectedGenre: slice.movieGenreFilter,
              onSelectGenre: (g) => ctrl.updateMovieExplorerFilters(
                genre: g,
                clearGenre: g == null,
              ),
            ),
          Expanded(
            child: movies.isEmpty && !showLatestShelf
                ? (slice.isLoadingMovies
                    ? const Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: MobileColors.accent,
                        ),
                      )
                    : MobileEmptyState(
                        icon: Icons.movie_outlined,
                        title: slice.moviesTotalCount == 0
                            ? 'Sin películas en tu biblioteca'
                            : 'Sin resultados con estos filtros',
                        message: slice.moviesTotalCount == 0
                            ? 'Añade una lista Xtream o M3U con películas desde Ajustes.'
                            : 'Prueba a quitar los filtros de plataforma o género.',
                        actionLabel: hasActiveFilters ? 'Limpiar filtros' : null,
                        onAction: hasActiveFilters
                            ? () => ctrl.updateMovieExplorerFilters(
                                  clearPlatform: true,
                                  clearGenre: true,
                                )
                            : null,
                      ))
                : showLatestShelf
                    ? CustomScrollView(
                        slivers: [
                          SliverToBoxAdapter(
                            child: _MobileLatestQualityShelf(
                              shelfKey: const Key('mobile_latest_movies_shelf'),
                              qualityBadgeLabel: '★ 6.5+',
                              catalogSectionTitle:
                                  movies.isNotEmpty ? 'Todas las películas' : null,
                              itemCount: latestMovies.length,
                              itemBuilder: (_, index) {
                                final movie = latestMovies[index];
                                return _MobilePosterGridTile(
                                  title: movie.cleanTitle,
                                  subtitle: movie.year?.toString() ??
                                      movie.canonicalGenre,
                                  posterUrl: movie.posterUrl,
                                  rating: VodTaxonomy.effectiveQualityRating(
                                    movie.rating,
                                    movie.imdbRating,
                                    movie.tmdbRating,
                                  ),
                                  isFavorite: movie.isFavorite,
                                  progress: movie.hasResume
                                      ? movie.watchProgress
                                      : null,
                                  onTap: () => onSelectMovie(movie),
                                );
                              },
                            ),
                          ),
                          if (movies.isNotEmpty)
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                14,
                                0,
                                14,
                                24 + MediaQuery.paddingOf(context).bottom,
                              ),
                              sliver: SliverGrid(
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3,
                                  childAspectRatio: 0.54,
                                  crossAxisSpacing: 10,
                                  mainAxisSpacing: 14,
                                ),
                                delegate: SliverChildBuilderDelegate(
                                  (_, index) {
                                    final movie = movies[index];
                                    return _MobilePosterGridTile(
                                      title: movie.cleanTitle,
                                      subtitle: movie.year?.toString() ??
                                          movie.canonicalGenre,
                                      posterUrl: movie.posterUrl,
                                      rating: movie.rating,
                                      isFavorite: movie.isFavorite,
                                      progress: movie.hasResume
                                          ? movie.watchProgress
                                          : null,
                                      onTap: () => onSelectMovie(movie),
                                    );
                                  },
                                  childCount: movies.length,
                                ),
                              ),
                            )
                          else
                            SliverToBoxAdapter(
                              child: SizedBox(
                                height: 24 + MediaQuery.paddingOf(context).bottom,
                              ),
                            ),
                        ],
                      )
                    : GridView.builder(
                        padding: EdgeInsets.fromLTRB(
                          14,
                          8,
                          14,
                          24 + MediaQuery.paddingOf(context).bottom,
                        ),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          childAspectRatio: 0.54,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 14,
                        ),
                        itemCount: movies.length,
                        itemBuilder: (_, index) {
                          final movie = movies[index];
                          return _MobilePosterGridTile(
                            title: movie.cleanTitle,
                            subtitle:
                                movie.year?.toString() ?? movie.canonicalGenre,
                            posterUrl: movie.posterUrl,
                            rating: movie.rating,
                            isFavorite: movie.isFavorite,
                            progress:
                                movie.hasResume ? movie.watchProgress : null,
                            onTap: () => onSelectMovie(movie),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// SERIES TAB
// ============================================================================

class MobileSeriesTab extends ConsumerWidget {
  final VoidCallback onOpenSearch;
  final ValueChanged<SeriesSummary> onSelectSeries;

  const MobileSeriesTab({
    super.key,
    required this.onOpenSearch,
    required this.onSelectSeries,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slice = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          seriesHomeData: s.seriesHomeData,
          visibleSeries: s.visibleSeries,
          seriesTotalCount: s.seriesTotalCount,
          seriesSortMode: s.seriesSortMode,
          seriesPlatformFilter: s.seriesPlatformFilter,
          seriesGenreFilter: s.seriesGenreFilter,
          isLoadingSeries: s.isLoadingSeries,
        ),
      ),
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);

    final platforms = slice.seriesHomeData.platformCounts.entries
        .where((e) => e.value > 0 && e.key != 'Otros')
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final genres = slice.seriesHomeData.genreCards
        .map((g) => g.genre)
        .where((g) => g.isNotEmpty && g != 'Otros')
        .toList();

    final seriesList = slice.visibleSeries;
    final hasActiveFilters =
        slice.seriesPlatformFilter != null || slice.seriesGenreFilter != null;
    final latestSeries = slice.seriesHomeData.latestQualitySeries;
    final showLatestShelf = !hasActiveFilters && latestSeries.isNotEmpty;
    final seriesLatestBadge = latestSeries.any((s) {
      final r = VodTaxonomy.effectiveQualityRating(
        s.rating,
        s.imdbRating,
        s.tmdbRating,
      );
      return r != null && r < VodTaxonomy.latestSeriesMinRating;
    })
        ? '★ 6.5+'
        : '★ 7.0+';

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _VodTabHeader(
            title: 'Series',
            totalCount: slice.seriesTotalCount,
            sortMode: slice.seriesSortMode,
            onSortChanged: ctrl.setSeriesSortMode,
            onOpenSearch: onOpenSearch,
          ),
          if (platforms.isNotEmpty || genres.isNotEmpty)
            _VodFilterBar(
              platforms: platforms.map((e) => e.key).toList(),
              selectedPlatform: slice.seriesPlatformFilter,
              onSelectPlatform: (p) => ctrl.updateSeriesExplorerFilters(
                platform: p,
                clearPlatform: p == null,
              ),
              genres: genres,
              selectedGenre: slice.seriesGenreFilter,
              onSelectGenre: (g) => ctrl.updateSeriesExplorerFilters(
                genre: g,
                clearGenre: g == null,
              ),
            ),
          Expanded(
            child: seriesList.isEmpty && !showLatestShelf
                ? (slice.isLoadingSeries
                    ? const Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: MobileColors.accent,
                        ),
                      )
                    : MobileEmptyState(
                        icon: Icons.video_library_outlined,
                        title: slice.seriesTotalCount == 0
                            ? 'Sin series en tu biblioteca'
                            : 'Sin resultados con estos filtros',
                        message: slice.seriesTotalCount == 0
                            ? 'Añade una lista Xtream o M3U con series desde Ajustes.'
                            : 'Prueba a quitar los filtros de plataforma o género.',
                        actionLabel: hasActiveFilters ? 'Limpiar filtros' : null,
                        onAction: hasActiveFilters
                            ? () => ctrl.updateSeriesExplorerFilters(
                                  clearPlatform: true,
                                  clearGenre: true,
                                )
                            : null,
                      ))
                : showLatestShelf
                    ? CustomScrollView(
                        slivers: [
                          SliverToBoxAdapter(
                            child: _MobileLatestQualityShelf(
                              shelfKey: const Key('mobile_latest_series_shelf'),
                              qualityBadgeLabel: seriesLatestBadge,
                              catalogSectionTitle:
                                  seriesList.isNotEmpty ? 'Todas las series' : null,
                              itemCount: latestSeries.length,
                              itemBuilder: (_, index) {
                                final series = latestSeries[index];
                                return _MobilePosterGridTile(
                                  title: series.seriesName,
                                  subtitle: series.year != null
                                      ? '${series.year}'
                                      : '${series.seasonCount} temp.',
                                  posterUrl: series.posterUrl,
                                  rating: VodTaxonomy.effectiveQualityRating(
                                    series.rating,
                                    series.imdbRating,
                                    series.tmdbRating,
                                  ),
                                  isFavorite: series.isFavorite,
                                  onTap: () => onSelectSeries(series),
                                );
                              },
                            ),
                          ),
                          if (seriesList.isNotEmpty)
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                14,
                                0,
                                14,
                                24 + MediaQuery.paddingOf(context).bottom,
                              ),
                              sliver: SliverGrid(
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3,
                                  childAspectRatio: 0.54,
                                  crossAxisSpacing: 10,
                                  mainAxisSpacing: 14,
                                ),
                                delegate: SliverChildBuilderDelegate(
                                  (_, index) {
                                    final series = seriesList[index];
                                    return _MobilePosterGridTile(
                                      title: series.seriesName,
                                      subtitle: series.year != null
                                          ? '${series.year}'
                                          : '${series.seasonCount} temp.',
                                      posterUrl: series.posterUrl,
                                      rating: series.rating,
                                      isFavorite: series.isFavorite,
                                      onTap: () => onSelectSeries(series),
                                    );
                                  },
                                  childCount: seriesList.length,
                                ),
                              ),
                            )
                          else
                            SliverToBoxAdapter(
                              child: SizedBox(
                                height: 24 + MediaQuery.paddingOf(context).bottom,
                              ),
                            ),
                        ],
                      )
                    : GridView.builder(
                        padding: EdgeInsets.fromLTRB(
                          14,
                          8,
                          14,
                          24 + MediaQuery.paddingOf(context).bottom,
                        ),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          childAspectRatio: 0.54,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 14,
                        ),
                        itemCount: seriesList.length,
                        itemBuilder: (_, index) {
                          final series = seriesList[index];
                          return _MobilePosterGridTile(
                            title: series.seriesName,
                            subtitle: series.year != null
                                ? '${series.year}'
                                : '${series.seasonCount} temp.',
                            posterUrl: series.posterUrl,
                            rating: series.rating,
                            isFavorite: series.isFavorite,
                            onTap: () => onSelectSeries(series),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// FAVORITES TAB
// ============================================================================

class MobileFavoritesTab extends ConsumerStatefulWidget {
  final VoidCallback onOpenSearch;
  final ValueChanged<Channel> onSelectChannel;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;

  const MobileFavoritesTab({
    super.key,
    required this.onOpenSearch,
    required this.onSelectChannel,
    required this.onSelectMovie,
    required this.onSelectSeries,
  });

  @override
  ConsumerState<MobileFavoritesTab> createState() => _MobileFavoritesTabState();
}

class _MobileFavoritesTabState extends ConsumerState<MobileFavoritesTab> {
  int _segment = 0; // 0 = Canales, 1 = Películas, 2 = Series
  bool _loading = true;
  bool _loadInFlight = false;
  bool _pendingReload = false;
  List<Channel> _favChannels = const [];
  List<VodItem> _favMovies = const [];
  List<SeriesSummary> _favSeries = const [];
  int? _lastPlaylistId;
  int _lastFavGroupCount = -1;
  List<VodItem>? _lastVisibleMoviesRef;
  List<SeriesSummary>? _lastVisibleSeriesRef;

  static int _favCountFromGroups(List<ChannelGroupSummary> groups) {
    for (final g in groups) {
      if (g.key == AppConstants.groupFavorites) return g.channelCount;
    }
    return 0;
  }

  @override
  void initState() {
    super.initState();
    final initial = ref.read(kromaControllerProvider);
    _lastPlaylistId = initial.activePlaylistId;
    _lastFavGroupCount = _favCountFromGroups(initial.groups);
    _lastVisibleMoviesRef = initial.visibleMovies;
    _lastVisibleSeriesRef = initial.visibleSeries;
    unawaited(_loadFavorites());
  }

  Future<void> _loadFavorites() async {
    if (_loadInFlight) {
      _pendingReload = true;
      return;
    }
    _loadInFlight = true;
    try {
      final state = ref.read(kromaControllerProvider);
      final repo = ref.read(iptvRepositoryProvider);
      final plId = state.activePlaylistId;
      final results = await Future.wait<dynamic>([
        repo.getChannelsForGroup(AppConstants.groupFavorites, playlistId: plId),
        repo.queryUnifiedMovies(
          playlistId: plId,
          onlyFavorites: true,
          limit: 200,
        ),
        repo.queryUnifiedSeries(
          playlistId: plId,
          onlyFavorites: true,
          limit: 200,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _favChannels = results[0] as List<Channel>;
        _favMovies = results[1] as List<VodItem>;
        _favSeries = results[2] as List<SeriesSummary>;
        _lastPlaylistId = plId;
        _loading = false;
      });
    } catch (e, st) {
      AppLog.swallowed('lib/features/mobile/mobile_vod_tabs.dart: swallowed error', e, st);
      if (mounted) setState(() => _loading = false);
    } finally {
      _loadInFlight = false;
      if (_pendingReload && mounted) {
        _pendingReload = false;
        unawaited(_loadFavorites());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Only watch lightweight identity/count references (zero O(N) scans per tick)
    final favSlice = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          activePlaylistId: s.activePlaylistId,
          favGroupCount: _favCountFromGroups(s.groups),
          visibleMovies: s.visibleMovies,
          visibleSeries: s.visibleSeries,
          playingChannelId: s.playingChannel?.id,
          nowPlayingEpg: s.nowPlayingEpg,
        ),
      ),
    );
    final changed = favSlice.activePlaylistId != _lastPlaylistId ||
        favSlice.favGroupCount != _lastFavGroupCount ||
        !identical(favSlice.visibleMovies, _lastVisibleMoviesRef) ||
        !identical(favSlice.visibleSeries, _lastVisibleSeriesRef);
    if (changed) {
      _lastPlaylistId = favSlice.activePlaylistId;
      _lastFavGroupCount = favSlice.favGroupCount;
      _lastVisibleMoviesRef = favSlice.visibleMovies;
      _lastVisibleSeriesRef = favSlice.visibleSeries;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadFavorites());
      });
    }

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Row(
              children: [
                const Text(
                  'Favoritos',
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: MobileColors.ink,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: widget.onOpenSearch,
                  tooltip: 'Buscar',
                  icon: const Icon(
                    Icons.search_rounded,
                    color: MobileColors.ink,
                    size: 24,
                  ),
                ),
              ],
            ),
          ),

          // Segmented control: Canales | Películas | Series
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: MobileColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: MobileColors.hairline),
              ),
              child: Row(
                children: [
                  _SegmentButton(
                    label: 'Canales (${_favChannels.length})',
                    selected: _segment == 0,
                    onTap: () => setState(() => _segment = 0),
                  ),
                  _SegmentButton(
                    label: 'Películas (${_favMovies.length})',
                    selected: _segment == 1,
                    onTap: () => setState(() => _segment = 1),
                  ),
                  _SegmentButton(
                    label: 'Series (${_favSeries.length})',
                    selected: _segment == 2,
                    onTap: () => setState(() => _segment = 2),
                  ),
                ],
              ),
            ),
          ),

          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: MobileColors.accent,
                    ),
                  )
                : RefreshIndicator(
                    color: MobileColors.accent,
                    backgroundColor: MobileColors.surfaceRaised,
                    onRefresh: _loadFavorites,
                    child: _buildSegmentBody(
                      playingChannelId: favSlice.playingChannelId,
                      nowPlayingEpg: favSlice.nowPlayingEpg,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentBody({
    required int? playingChannelId,
    required Map<String, dynamic> nowPlayingEpg,
  }) {
    final ctrl = ref.read(kromaControllerProvider.notifier);

    if (_segment == 0) {
      if (_favChannels.isEmpty) {
        return const MobileEmptyState(
          icon: Icons.star_outline_rounded,
          title: 'Sin canales favoritos',
          message: 'Pulsa la estrella en cualquier canal de TV en vivo para tenerlo aquí a mano.',
        );
      }
      return ListView.builder(
        padding: EdgeInsets.fromLTRB(
          16,
          4,
          12,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        itemCount: _favChannels.length,
        itemExtent: 64,
        itemBuilder: (_, index) {
          final ch = _favChannels[index];
          final liveProg = AppDatabase.lookupLiveProgram(
            ch,
            ref.read(kromaControllerProvider).nowPlayingEpg,
          );
          final isPlaying = playingChannelId == ch.id;
          return InkWell(
            onTap: () => widget.onSelectChannel(ch),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  ChannelLogoTile(
                    logoUrl: ch.logoUrl,
                    channelName: ch.name,
                    width: 64,
                    height: 44,
                    highlighted: isPlaying,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ch.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w500,
                            color: isPlaying
                                ? MobileColors.accent
                                : MobileColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          liveProg?.title ?? 'Sin información',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 12.5,
                            color: MobileColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () async {
                      await ctrl.toggleFavorite(ch);
                      await _loadFavorites();
                    },
                    icon: const Icon(
                      Icons.star_rounded,
                      size: 20,
                      color: MobileColors.accent,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    }

    if (_segment == 1) {
      if (_favMovies.isEmpty) {
        return const MobileEmptyState(
          icon: Icons.movie_outlined,
          title: 'Sin películas favoritas',
          message: 'Abre una película y pulsa Favorito para guardarla en esta lista.',
        );
      }
      return GridView.builder(
        padding: EdgeInsets.fromLTRB(
          14,
          4,
          14,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          childAspectRatio: 0.54,
          crossAxisSpacing: 10,
          mainAxisSpacing: 14,
        ),
        itemCount: _favMovies.length,
        itemBuilder: (_, index) {
          final m = _favMovies[index];
          return _MobilePosterGridTile(
            title: m.cleanTitle,
            subtitle: m.year?.toString() ?? m.canonicalGenre,
            posterUrl: m.posterUrl,
            rating: m.rating,
            isFavorite: true,
            progress: m.hasResume ? m.watchProgress : null,
            onTap: () => widget.onSelectMovie(m),
          );
        },
      );
    }

    if (_favSeries.isEmpty) {
      return const MobileEmptyState(
        icon: Icons.video_library_outlined,
        title: 'Sin series favoritas',
        message: 'Abre una serie y pulsa Favorito para seguirla desde aquí.',
      );
    }
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(
        14,
        4,
        14,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        childAspectRatio: 0.54,
        crossAxisSpacing: 10,
        mainAxisSpacing: 14,
      ),
      itemCount: _favSeries.length,
      itemBuilder: (_, index) {
        final s = _favSeries[index];
        return _MobilePosterGridTile(
          title: s.seriesName,
          subtitle: s.year?.toString() ?? '${s.seasonCount} temp.',
          posterUrl: s.posterUrl,
          rating: s.rating,
          isFavorite: true,
          onTap: () => widget.onSelectSeries(s),
        );
      },
    );
  }
}


// ============================================================================
// SHARED VOD HELPERS
// ============================================================================

class _VodTabHeader extends StatelessWidget {
  final String title;
  final int totalCount;
  final VodSortMode sortMode;
  final ValueChanged<VodSortMode> onSortChanged;
  final VoidCallback onOpenSearch;

  const _VodTabHeader({
    required this.title,
    required this.totalCount,
    required this.sortMode,
    required this.onSortChanged,
    required this.onOpenSearch,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 20,
              fontWeight: FontWeight.w600,
              color: MobileColors.ink,
            ),
          ),
          if (totalCount > 0) ...[
            const SizedBox(width: 8),
            Text(
              '$totalCount',
              style: const TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 13,
                color: MobileColors.inkMuted,
              ),
            ),
          ],
          const Spacer(),
          PopupMenuButton<VodSortMode>(
            tooltip: 'Ordenar',
            initialValue: sortMode,
            onSelected: onSortChanged,
            icon: const Icon(
              Icons.sort_rounded,
              color: MobileColors.ink,
              size: 22,
            ),
            itemBuilder: (_) => VodSortMode.values
                .map(
                  (m) => PopupMenuItem(
                    value: m,
                    child: Text(m.label),
                  ),
                )
                .toList(),
          ),
          IconButton(
            onPressed: onOpenSearch,
            tooltip: 'Buscar',
            icon: const Icon(
              Icons.search_rounded,
              color: MobileColors.ink,
              size: 24,
            ),
          ),
        ],
      ),
    );
  }
}

class _VodFilterBar extends StatelessWidget {
  final List<String> platforms;
  final String? selectedPlatform;
  final ValueChanged<String?> onSelectPlatform;
  final List<String> genres;
  final String? selectedGenre;
  final ValueChanged<String?> onSelectGenre;

  const _VodFilterBar({
    required this.platforms,
    required this.selectedPlatform,
    required this.onSelectPlatform,
    required this.genres,
    required this.selectedGenre,
    required this.onSelectGenre,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (platforms.isNotEmpty)
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              children: [
                _FilterChipPill(
                  label: 'Todas',
                  selected: selectedPlatform == null,
                  onTap: () => onSelectPlatform(null),
                ),
                for (final p in platforms.take(10))
                  _FilterChipPill(
                    label: p,
                    selected: selectedPlatform == p,
                    onTap: () => onSelectPlatform(selectedPlatform == p ? null : p),
                  ),
              ],
            ),
          ),
        if (genres.isNotEmpty) ...[
          const SizedBox(height: 6),
          SizedBox(
            height: 32,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              children: [
                _FilterChipPill(
                  label: 'Todos los géneros',
                  selected: selectedGenre == null,
                  compact: true,
                  onTap: () => onSelectGenre(null),
                ),
                for (final g in genres.take(14))
                  _FilterChipPill(
                    label: g,
                    selected: selectedGenre == g,
                    compact: true,
                    onTap: () => onSelectGenre(selectedGenre == g ? null : g),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 6),
      ],
    );
  }
}

class _FilterChipPill extends StatelessWidget {
  final String label;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  const _FilterChipPill({
    required this.label,
    required this.selected,
    this.compact = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 7),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: compact ? 11 : 13),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? MobileColors.ink : MobileColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? MobileColors.ink : MobileColors.hairline,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: compact ? 12 : 12.5,
              fontWeight: FontWeight.w600,
              color: selected ? MobileColors.canvas : MobileColors.inkSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileLatestQualityShelf extends StatelessWidget {
  final Key shelfKey;
  final String qualityBadgeLabel;
  final String? catalogSectionTitle;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  const _MobileLatestQualityShelf({
    required this.shelfKey,
    required this.qualityBadgeLabel,
    this.catalogSectionTitle,
    required this.itemCount,
    required this.itemBuilder,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: Row(
            children: [
              const Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Últimas novedades',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        color: MobileColors.ink,
                      ),
                    ),
                    Text(
                      'Estrenos populares',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: MobileColors.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: MobileColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  border: Border.all(color: MobileColors.hairline),
                ),
                child: Text(
                  qualityBadgeLabel,
                  style: const TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: MobileColors.accent,
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 204,
          child: ListView.separated(
            key: shelfKey,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            itemCount: itemCount,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) => SizedBox(
              width: 108,
              child: itemBuilder(context, index),
            ),
          ),
        ),
        if (catalogSectionTitle != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
            child: Text(
              catalogSectionTitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: MobileColors.inkSecondary,
              ),
            ),
          ),
      ],
    );
  }
}

class _MobilePosterGridTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final String? posterUrl;
  final double? rating;
  final bool isFavorite;
  final double? progress;
  final VoidCallback onTap;

  const _MobilePosterGridTile({
    required this.title,
    required this.subtitle,
    required this.posterUrl,
    required this.rating,
    required this.isFavorite,
    this.progress,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MobileMediaImage(
                    imageUrl: posterUrl,
                    fallbackTitle: title,
                    borderRadius: 9,
                    cacheWidth: 220,
                  ),
                  if (rating != null && rating! > 0)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          rating!.toStringAsFixed(1),
                          style: const TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: MobileColors.accent,
                          ),
                        ),
                      ),
                    ),
                  if (progress != null)
                    Positioned(
                      left: 6,
                      right: 6,
                      bottom: 6,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: progress!,
                          minHeight: 3,
                          backgroundColor: Colors.black54,
                          valueColor: const AlwaysStoppedAnimation(
                            MobileColors.accent,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: MobileColors.ink,
              ),
            ),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 11,
                color: MobileColors.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SegmentButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 160),
          ),
          padding: const EdgeInsets.symmetric(vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? MobileColors.surfaceRaised : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? MobileColors.ink : MobileColors.inkSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

