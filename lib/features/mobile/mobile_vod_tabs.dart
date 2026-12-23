import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../data/db/app_database.dart';
import '../../data/models/channel.dart';
import '../../data/models/vod_item.dart';
import '../../player/iptv_player_controller.dart';
import 'mobile_theme.dart';
import '../../core/utils/app_log.dart';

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
            child: movies.isEmpty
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
                        actionLabel: (slice.moviePlatformFilter != null ||
                                slice.movieGenreFilter != null)
                            ? 'Limpiar filtros'
                            : null,
                        onAction: (slice.moviePlatformFilter != null ||
                                slice.movieGenreFilter != null)
                            ? () => ctrl.updateMovieExplorerFilters(
                                  clearPlatform: true,
                                  clearGenre: true,
                                )
                            : null,
                      ))
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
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
                        subtitle: movie.year?.toString() ?? movie.canonicalGenre,
                        posterUrl: movie.posterUrl,
                        rating: movie.rating,
                        isFavorite: movie.isFavorite,
                        progress: movie.hasResume ? movie.watchProgress : null,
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
            child: seriesList.isEmpty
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
                        actionLabel: (slice.seriesPlatformFilter != null ||
                                slice.seriesGenreFilter != null)
                            ? 'Limpiar filtros'
                            : null,
                        onAction: (slice.seriesPlatformFilter != null ||
                                slice.seriesGenreFilter != null)
                            ? () => ctrl.updateSeriesExplorerFilters(
                                  clearPlatform: true,
                                  clearGenre: true,
                                )
                            : null,
                      ))
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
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
  List<Channel> _favChannels = const [];
  List<VodItem> _favMovies = const [];
  List<SeriesSummary> _favSeries = const [];
  int? _lastPlaylistId;
  int _lastFavSig = -1;

  @override
  void initState() {
    super.initState();
    unawaited(_loadFavorites());
  }

  Future<void> _loadFavorites() async {
    final state = ref.read(kromaControllerProvider);
    final repo = ref.read(iptvRepositoryProvider);
    final plId = state.activePlaylistId;
    try {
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
    }
  }

  @override
  Widget build(BuildContext context) {
    final favSlice = ref.watch(
      kromaControllerProvider.select(
        (s) {
          final favGroupCount = s.groups
                  .where((g) => g.key == AppConstants.groupFavorites)
                  .firstOrNull
                  ?.channelCount ??
              0;
          return (
            activePlaylistId: s.activePlaylistId,
            favGroupCount: favGroupCount,
            favMovieCount: s.visibleMovies.where((m) => m.isFavorite).length,
            favSeriesCount: s.visibleSeries.where((x) => x.isFavorite).length,
            playingChannelId: s.playingChannel?.id,
            nowPlayingEpg: s.nowPlayingEpg,
          );
        },
      ),
    );
    final sig = Object.hash(
      favSlice.activePlaylistId,
      favSlice.favGroupCount,
      favSlice.favMovieCount,
      favSlice.favSeriesCount,
    );
    if (sig != _lastFavSig || favSlice.activePlaylistId != _lastPlaylistId) {
      _lastFavSig = sig;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadFavorites();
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
        padding: const EdgeInsets.fromLTRB(16, 4, 12, 24),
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
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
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
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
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
// MOBILE DETAIL SHEETS (MOVIE & SERIES)
// ============================================================================

class MobileMovieDetailSheet extends ConsumerStatefulWidget {
  final VodItem movie;
  final Future<void> Function(VodItem movie, {bool resume}) onPlay;

  const MobileMovieDetailSheet({
    super.key,
    required this.movie,
    required this.onPlay,
  });

  static Future<void> show(
    BuildContext context, {
    required VodItem movie,
    required Future<void> Function(VodItem movie, {bool resume}) onPlay,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => MobileMovieDetailSheet(movie: movie, onPlay: onPlay),
    );
  }

  @override
  ConsumerState<MobileMovieDetailSheet> createState() =>
      _MobileMovieDetailSheetState();
}

class _MobileMovieDetailSheetState
    extends ConsumerState<MobileMovieDetailSheet> {
  late VodItem _movie;

  @override
  void initState() {
    super.initState();
    _movie = widget.movie;
    unawaited(_enrich());
  }

  Future<void> _enrich() async {
    final enriched = await ref
        .read(kromaControllerProvider.notifier)
        .enrichMovieIfNeeded(_movie);
    if (mounted) setState(() => _movie = enriched);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final art = (_movie.backdropUrl?.isNotEmpty ?? false)
        ? _movie.backdropUrl
        : _movie.posterUrl;

    return DraggableScrollableSheet(
      initialChildSize: 0.86,
      minChildSize: 0.55,
      maxChildSize: 0.94,
      builder: (_, scrollController) => Container(
        decoration: const BoxDecoration(
          color: MobileColors.canvas,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListView(
          controller: scrollController,
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            // Backdrop header
            SizedBox(
              height: 220,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MobileMediaImage(
                    imageUrl: art,
                    fallbackTitle: _movie.cleanTitle,
                    borderRadius: 0,
                  ),
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x44000000),
                          Color(0xBB060709),
                          MobileColors.canvas,
                        ],
                        stops: [0.0, 0.7, 1.0],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: IconButton(
                      onPressed: () => Navigator.pop(context),
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black54,
                      ),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: MobileColors.ink,
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 8,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        MobileMediaImage(
                          imageUrl: _movie.posterUrl,
                          fallbackTitle: _movie.cleanTitle,
                          width: 82,
                          height: 122,
                          borderRadius: 8,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _movie.cleanTitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: AppFonts.sans,
                                  fontSize: 19,
                                  fontWeight: FontWeight.w700,
                                  color: MobileColors.ink,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  if (_movie.rating != null &&
                                      _movie.rating! > 0)
                                    _MetaPill(
                                      icon: Icons.star_rounded,
                                      text: _movie.rating!.toStringAsFixed(1),
                                      accent: true,
                                    ),
                                  if (_movie.year != null)
                                    _MetaPill(text: '${_movie.year}'),
                                  if (_movie.runtime != null &&
                                      _movie.runtime!.isNotEmpty)
                                    _MetaPill(text: _movie.runtime!),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Action buttons
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () {
                            Navigator.pop(context);
                            widget.onPlay(_movie, resume: _movie.hasResume);
                          },
                          icon: const Icon(Icons.play_arrow_rounded, size: 22),
                          label: Text(
                            _movie.hasResume
                                ? 'Reanudar (${_movie.remainingTimeLabel})'
                                : 'Reproducir',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton(
                        onPressed: () async {
                          await ctrl.toggleVodFavorite(_movie);
                          if (mounted) {
                            setState(() {
                              _movie = _movie.copyWith(
                                isFavorite: !_movie.isFavorite,
                              );
                            });
                          }
                        },
                        child: Icon(
                          _movie.isFavorite
                              ? Icons.star_rounded
                              : Icons.star_outline_rounded,
                          color: _movie.isFavorite
                              ? MobileColors.accent
                              : MobileColors.ink,
                        ),
                      ),
                    ],
                  ),

                  if (_movie.hasResume) ...[
                    const SizedBox(height: 10),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        widget.onPlay(_movie, resume: false);
                      },
                      icon: const Icon(Icons.replay_rounded, size: 18),
                      label: const Text('Ver desde el principio'),
                    ),
                  ],

                  if (_movie.genres != null &&
                      _movie.genres!.trim().isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      _movie.genres!.replaceAll(',', ' · '),
                      style: const TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 13,
                        color: MobileColors.inkSecondary,
                      ),
                    ),
                  ],

                  if (_movie.plot != null && _movie.plot!.trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      _movie.plot!.trim(),
                      style: const TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 14,
                        height: 1.5,
                        color: MobileColors.ink,
                      ),
                    ),
                  ],

                  if (_movie.directorList.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _CreditLine(
                      label: 'Dirección',
                      value: _movie.directorList.join(', '),
                    ),
                  ],
                  if (_movie.castList.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _CreditLine(
                      label: 'Reparto',
                      value: _movie.castList.take(8).join(', '),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MobileSeriesDetailSheet extends ConsumerStatefulWidget {
  final SeriesSummary series;
  final Future<void> Function(VodItem episode, List<VodItem> allEpisodes)
      onPlayEpisode;

  const MobileSeriesDetailSheet({
    super.key,
    required this.series,
    required this.onPlayEpisode,
  });

  static Future<void> show(
    BuildContext context, {
    required SeriesSummary series,
    required Future<void> Function(VodItem episode, List<VodItem> allEpisodes)
        onPlayEpisode,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => MobileSeriesDetailSheet(
        series: series,
        onPlayEpisode: onPlayEpisode,
      ),
    );
  }

  @override
  ConsumerState<MobileSeriesDetailSheet> createState() =>
      _MobileSeriesDetailSheetState();
}

class _MobileSeriesDetailSheetState
    extends ConsumerState<MobileSeriesDetailSheet> {
  late SeriesSummary _series;
  bool _loadingEpisodes = true;
  String? _episodesError;
  List<VodItem> _episodes = const [];
  List<int> _seasons = const [];
  int _selectedSeason = 1;

  @override
  void initState() {
    super.initState();
    _series = widget.series;
    unawaited(_load());
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loadingEpisodes = true;
        _episodesError = null;
      });
    }
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final repo = ref.read(iptvRepositoryProvider);
    final enrichedFuture = ctrl.enrichSeriesIfNeeded(_series);
    List<VodItem> eps = const [];
    String? errorMessage;
    try {
      eps = await repo.getEpisodesForSeries(
        _series.seriesName,
        playlistId: _series.playlistId,
        seriesSummary: _series,
      );
    } catch (e) {
      errorMessage = e.toString().replaceFirst('Exception: ', '');
    }

    final enriched = await enrichedFuture;
    if (!mounted) return;

    final seasonSet = <int>{};
    for (final e in eps) {
      seasonSet.add(e.seasonNumber ?? 1);
    }
    final seasons = seasonSet.toList()..sort();

    // Default to the season of the most recently watched episode, if any
    var defaultSeason = seasons.isNotEmpty ? seasons.first : 1;
    final resumed = eps.where((e) => e.hasResume || e.lastWatchedMs != null).toList()
      ..sort((a, b) => (b.lastWatchedMs ?? 0).compareTo(a.lastWatchedMs ?? 0));
    if (resumed.isNotEmpty) {
      defaultSeason = resumed.first.seasonNumber ?? defaultSeason;
    }

    setState(() {
      _series = enriched;
      _episodes = eps;
      _episodesError = errorMessage;
      _seasons = seasons;
      _selectedSeason = defaultSeason;
      _loadingEpisodes = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final art = (_series.backdropUrl?.isNotEmpty ?? false)
        ? _series.backdropUrl
        : _series.posterUrl;
    final seasonEpisodes = _episodes
        .where((e) => (e.seasonNumber ?? 1) == _selectedSeason)
        .toList();

    return DraggableScrollableSheet(
      initialChildSize: 0.90,
      minChildSize: 0.60,
      maxChildSize: 0.96,
      builder: (_, scrollController) => Container(
        decoration: const BoxDecoration(
          color: MobileColors.canvas,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListView(
          controller: scrollController,
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            SizedBox(
              height: 210,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MobileMediaImage(
                    imageUrl: art,
                    fallbackTitle: _series.seriesName,
                    borderRadius: 0,
                  ),
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x44000000),
                          Color(0xBB060709),
                          MobileColors.canvas,
                        ],
                        stops: [0.0, 0.72, 1.0],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: IconButton(
                      onPressed: () => Navigator.pop(context),
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black54,
                      ),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: MobileColors.ink,
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 8,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _series.seriesName,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: AppFonts.sans,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  color: MobileColors.ink,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  if (_series.rating != null &&
                                      _series.rating! > 0)
                                    _MetaPill(
                                      icon: Icons.star_rounded,
                                      text: _series.rating!.toStringAsFixed(1),
                                      accent: true,
                                    ),
                                  if (_series.year != null)
                                    _MetaPill(text: '${_series.year}'),
                                  _MetaPill(
                                    text:
                                        '${_seasons.isNotEmpty ? _seasons.length : _series.seasonCount} temp.',
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: () async {
                            await ctrl.toggleSeriesFavorite(_series);
                            if (mounted) {
                              setState(() {
                                _series = _series.copyWith(
                                  isFavorite: !_series.isFavorite,
                                );
                              });
                            }
                          },
                          child: Icon(
                            _series.isFavorite
                                ? Icons.star_rounded
                                : Icons.star_outline_rounded,
                            color: _series.isFavorite
                                ? MobileColors.accent
                                : MobileColors.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_series.plot != null && _series.plot!.trim().isNotEmpty) ...[
                    Text(
                      _series.plot!.trim(),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 13.5,
                        height: 1.45,
                        color: MobileColors.inkSecondary,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Season selector pills
                  if (_seasons.isNotEmpty) ...[
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _seasons.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) {
                          final s = _seasons[idx];
                          final selected = s == _selectedSeason;
                          return GestureDetector(
                            onTap: () => setState(() => _selectedSeason = s),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: selected
                                    ? MobileColors.ink
                                    : MobileColors.surfaceRaised,
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: Text(
                                'Temporada $s',
                                style: TextStyle(
                                  fontFamily: AppFonts.sans,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: selected
                                      ? MobileColors.canvas
                                      : MobileColors.inkSecondary,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  if (_loadingEpisodes)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 36),
                      child: Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: MobileColors.accent,
                        ),
                      ),
                    )
                  else if (seasonEpisodes.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _episodesError ??
                                  'No se encontraron episodios para esta serie.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontFamily: AppFonts.sans,
                                fontSize: 13.5,
                                color: MobileColors.inkSecondary,
                              ),
                            ),
                            if (_episodesError != null) ...[
                              const SizedBox(height: 12),
                              TextButton.icon(
                                onPressed: () => unawaited(_load()),
                                icon: const Icon(Icons.refresh_rounded, size: 16),
                                label: const Text('Reintentar'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    )
                  else
                    ...seasonEpisodes.map((ep) {
                      return InkWell(
                        onTap: () {
                          Navigator.pop(context);
                          widget.onPlayEpisode(ep, _episodes);
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: MobileColors.surface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: MobileColors.hairline),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: MobileColors.surfaceRaised,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Icon(
                                  ep.isWatched
                                      ? Icons.check_rounded
                                      : Icons.play_arrow_rounded,
                                  color: ep.isWatched
                                      ? MobileColors.playingGreen
                                      : MobileColors.ink,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${ep.episodeCode} · ${ep.cleanTitle}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontFamily: AppFonts.sans,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w500,
                                        color: MobileColors.ink,
                                      ),
                                    ),
                                    if (ep.hasResume) ...[
                                      const SizedBox(height: 6),
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(2),
                                        child: LinearProgressIndicator(
                                          value: ep.watchProgress,
                                          minHeight: 3,
                                          backgroundColor:
                                              MobileColors.surfaceRaised,
                                          valueColor:
                                              const AlwaysStoppedAnimation(
                                            MobileColors.accent,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
          ],
        ),
      ),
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
    return GestureDetector(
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
          duration: const Duration(milliseconds: 160),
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

class _MetaPill extends StatelessWidget {
  final IconData? icon;
  final String text;
  final bool accent;

  const _MetaPill({this.icon, required this.text, this.accent = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: MobileColors.surfaceRaised,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(
              icon,
              size: 13,
              color: accent ? MobileColors.accent : MobileColors.inkSecondary,
            ),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: accent ? MobileColors.accent : MobileColors.ink,
            ),
          ),
        ],
      ),
    );
  }
}

class _CreditLine extends StatelessWidget {
  final String label;
  final String value;

  const _CreditLine({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return RichText(
      text: TextSpan(
        style: const TextStyle(
          fontFamily: AppFonts.sans,
          fontSize: 13,
          height: 1.4,
        ),
        children: [
          TextSpan(
            text: '$label: ',
            style: const TextStyle(
              color: MobileColors.inkSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          TextSpan(
            text: value,
            style: const TextStyle(color: MobileColors.ink),
          ),
        ],
      ),
    );
  }
}
