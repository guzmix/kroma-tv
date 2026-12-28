import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/channel_name_normalizer.dart';
import '../../../core/utils/platform_capabilities.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/vod_item.dart';
import '../../../data/services/media_metadata_service.dart';
import '../../../data/services/vod_taxonomy.dart';
import '../../../player/iptv_player_controller.dart';
import '../vod_detail_logic.dart';
import 'vod_detail_dialogs.dart';
import 'vod_detail_widgets.dart';
import 'vod_nuvio_shelves.dart';
import 'vod_poster_card.dart';

/// Editorial Cinema Movies & Series Experience:
/// - Mode 1 (Default): Full-bleed Hero Banner + Continue Watching + Top 25
///   + Platforms + Unified Genres + Decades + Genre Carousels.
/// - Mode 2 (Explorer): Cross-platform unified grid with borderless combinable filters.
const String _kAllFilterSentinel = '__ALL__';

/// Responsive poster-grid and horizontal-shelf sizing so cover-only views
/// stay compact and legible (7+ columns on 960dp Fire TV / Android TV and
/// 9-10 columns on desktop, instead of 5 oversized posters).
enum _CuratedShelfStyle { poster, landscape, spotlight }

class _CuratedShelf {
  final String id;
  final String title;
  final String subtitle;
  final String? eyebrowTag;
  final _CuratedShelfStyle style;
  final bool isSeries;
  final List<VodItem> movies;
  final List<SeriesSummary> series;

  const _CuratedShelf.movies({
    required this.id,
    required this.title,
    required this.subtitle,
    this.eyebrowTag,
    this.style = _CuratedShelfStyle.poster,
    required this.movies,
  })  : isSeries = false,
        series = const [];

  const _CuratedShelf.series({
    required this.id,
    required this.title,
    required this.subtitle,
    this.eyebrowTag,
    this.style = _CuratedShelfStyle.poster,
    required this.series,
  })  : isSeries = true,
        movies = const [];
}

class VodLayoutMetrics {
  final double maxCrossAxisExtent;
  final double childAspectRatio;
  final double crossAxisSpacing;
  final double mainAxisSpacing;
  final double horizontalPadding;
  final double shelfCardWidth;
  final double shelfHeight;
  final double verticalCacheExtent;
  final double gridCacheExtent;

  const VodLayoutMetrics({
    required this.maxCrossAxisExtent,
    required this.childAspectRatio,
    required this.crossAxisSpacing,
    required this.mainAxisSpacing,
    required this.horizontalPadding,
    required this.shelfCardWidth,
    required this.shelfHeight,
    required this.verticalCacheExtent,
    required this.gridCacheExtent,
  });

  factory VodLayoutMetrics.forViewport(
    double width, {
    required bool isAndroid,
  }) {
    final compact = isAndroid || width <= 1080;
    if (compact) {
      return VodLayoutMetrics(
        maxCrossAxisExtent: 162,
        childAspectRatio: 0.67,
        crossAxisSpacing: 14,
        mainAxisSpacing: 16,
        horizontalPadding: 22,
        shelfCardWidth: 162,
        shelfHeight: 242,
        verticalCacheExtent: isAndroid ? 260 : 560,
        gridCacheExtent: isAndroid ? 280 : 600,
      );
    }
    return const VodLayoutMetrics(
      maxCrossAxisExtent: 196,
      childAspectRatio: 0.67,
      crossAxisSpacing: 16,
      mainAxisSpacing: 18,
      horizontalPadding: 26,
      shelfCardWidth: 196,
      shelfHeight: 294,
      verticalCacheExtent: 640,
      gridCacheExtent: 640,
    );
  }

  /// Exact column count Flutter's [SliverGridDelegateWithMaxCrossAxisExtent]
  /// yields for a given viewport width.
  int columnCountForWidth(double width) {
    final available =
        (width - horizontalPadding * 2).clamp(1.0, double.infinity);
    return ((available + crossAxisSpacing) /
            (maxCrossAxisExtent + crossAxisSpacing))
        .ceil()
        .clamp(2, 20);
  }
}

class VodCatalogFocusHandle {
  bool Function()? _focusHero;

  bool focusHero() => _focusHero?.call() ?? false;
}

class VodCatalogView extends ConsumerStatefulWidget {
  final bool isSeries;
  final VoidCallback onOpenPlaylists;
  final VodCatalogFocusHandle? focusHandle;
  final VoidCallback? onFocusHeader;
  final double topOverlayInset;

  const VodCatalogView({
    super.key,
    required this.isSeries,
    required this.onOpenPlaylists,
    this.focusHandle,
    this.onFocusHeader,
    this.topOverlayInset = 0.0,
  });

  @override
  ConsumerState<VodCatalogView> createState() => _VodCatalogViewState();
}

class _VodCatalogViewState extends ConsumerState<VodCatalogView> {
  final TextEditingController _explorerSearchCtrl = TextEditingController();
  final ScrollController _homeScrollCtrl = ScrollController();
  final FocusNode _heroPrimaryFocusNode = FocusNode(debugLabel: 'VodHeroCta');
  final Map<String, NuvioShelfFocusHandle> _shelfHandles = {};
  Timer? _searchDebounce;
  VodHomeData? _cachedCuratedHome;
  bool? _cachedCuratedIsSeries;
  int? _cachedCuratedDayKey;
  List<_CuratedShelf> _cachedCuratedShelves = const [];

  static const Set<String> _movieAdrenalineGenres = {
    'acción',
    'accion',
    'thriller',
    'suspense',
    'crimen',
    'aventura',
  };
  static const Set<String> _feelGoodGenres = {
    'comedia',
    'animación',
    'animacion',
    'familia',
  };
  static const Set<String> _movieDarkGenres = {
    'terror',
    'misterio',
    'ciencia ficción',
    'ciencia ficcion',
    'fantasía',
    'fantasia',
  };
  static const Set<String> _movieStoriesGenres = {
    'drama',
    'romance',
    'historia',
    'documental',
    'biografía',
  };
  static const Set<String> _movieMindbenderGenres = {
    'ciencia ficción',
    'ciencia ficcion',
    'misterio',
    'thriller',
  };
  static const Set<String> _seriesThrillerGenres = {
    'thriller',
    'crimen',
    'acción',
    'accion',
    'misterio',
    'ciencia ficción',
    'ciencia ficcion',
  };
  static const Set<String> _seriesWorldsGenres = {
    'ciencia ficción',
    'ciencia ficcion',
    'fantasía',
    'fantasia',
    'aventura',
  };

  List<_CuratedShelf> _getCuratedShelves(
    VodHomeData home,
    KromaController ctrl,
  ) {
    final now = DateTime.now();
    final dayKey = now.year * 10000 + now.month * 100 + now.day;
    if (identical(_cachedCuratedHome, home) &&
        _cachedCuratedIsSeries == widget.isSeries &&
        _cachedCuratedDayKey == dayKey) {
      return _cachedCuratedShelves;
    }
    final built = widget.isSeries
        ? _buildCuratedSeriesShelves(home, ctrl)
        : _buildCuratedMovieShelves(home, ctrl);
    _cachedCuratedHome = home;
    _cachedCuratedIsSeries = widget.isSeries;
    _cachedCuratedDayKey = dayKey;
    _cachedCuratedShelves = built;
    return built;
  }

  NuvioShelfFocusHandle _handleFor(String key) =>
      _shelfHandles.putIfAbsent(key, NuvioShelfFocusHandle.new);

  @override
  void initState() {
    super.initState();
    widget.focusHandle?._focusHero = _focusHeroFromHeader;
    _heroPrimaryFocusNode.addListener(_onHeroFocusChanged);
  }

  void _onHeroFocusChanged() {
    if (_heroPrimaryFocusNode.hasFocus &&
        _homeScrollCtrl.hasClients &&
        _homeScrollCtrl.offset > 2) {
      _homeScrollCtrl.animateTo(
        0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      );
    }
  }

  bool _focusHeroFromHeader() {
    if (!mounted) return false;
    final state = ref.read(kromaControllerProvider);
    final explorerOpen =
        widget.isSeries ? state.seriesExplorerOpen : state.movieExplorerOpen;
    if (explorerOpen) return false;

    if (_homeScrollCtrl.hasClients && _homeScrollCtrl.offset > 2) {
      // Jump immediately to top if hero sliver was scrolled out of view so its FocusNode mounts.
      if (!_heroPrimaryFocusNode.canRequestFocus) {
        _homeScrollCtrl.jumpTo(0);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _heroPrimaryFocusNode.canRequestFocus) {
            _heroPrimaryFocusNode.requestFocus();
          }
        });
        return true;
      }
      _homeScrollCtrl.animateTo(
        0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      );
    }
    if (_heroPrimaryFocusNode.canRequestFocus) {
      _heroPrimaryFocusNode.requestFocus();
      return true;
    }
    return false;
  }

  @override
  void didUpdateWidget(covariant VodCatalogView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusHandle != widget.focusHandle) {
      if (oldWidget.focusHandle?._focusHero == _focusHeroFromHeader) {
        oldWidget.focusHandle?._focusHero = null;
      }
      widget.focusHandle?._focusHero = _focusHeroFromHeader;
    }
    if (oldWidget.isSeries != widget.isSeries) {
      final s = ref.read(kromaControllerProvider);
      _explorerSearchCtrl.text =
          widget.isSeries ? s.seriesSearchQuery : s.movieSearchQuery;
      if (_homeScrollCtrl.hasClients) {
        _homeScrollCtrl.jumpTo(0);
      }
    }
  }

  @override
  void dispose() {
    if (widget.focusHandle?._focusHero == _focusHeroFromHeader) {
      widget.focusHandle?._focusHero = null;
    }
    _heroPrimaryFocusNode.removeListener(_onHeroFocusChanged);
    _searchDebounce?.cancel();
    _homeScrollCtrl.dispose();
    _heroPrimaryFocusNode.dispose();
    _explorerSearchCtrl.dispose();
    super.dispose();
  }

  void _focusHeroTop() {
    if (_homeScrollCtrl.hasClients && _homeScrollCtrl.offset > 0) {
      _homeScrollCtrl.animateTo(
        0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      );
    }
    if (_heroPrimaryFocusNode.canRequestFocus) {
      _heroPrimaryFocusNode.requestFocus();
    } else {
      widget.onFocusHeader?.call();
    }
  }

  void _openMovieDetail(VodItem movie) {
    showDialog<void>(
      context: context,
      barrierColor: AppColors.canvas,
      builder: (_) => MovieDetailDialog(movie: movie),
    );
  }

  void _openSeriesDetail(SeriesSummary series) {
    showDialog<void>(
      context: context,
      barrierColor: AppColors.canvas,
      builder: (_) => SeriesDetailDialog(series: series),
    );
  }

  void _onSearchChanged(String raw) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      final ctrl = ref.read(kromaControllerProvider.notifier);
      if (widget.isSeries) {
        ctrl.updateSeriesExplorerFilters(searchQuery: raw.trim());
      } else {
        ctrl.updateMovieExplorerFilters(searchQuery: raw.trim());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final slice = ref.watch(
      kromaControllerProvider.select((s) {
        if (widget.isSeries) {
          return (
            totalInDb: s.seriesTotalCount,
            isHydrating: s.isHydratingVod,
            isLoadingSection: s.isLoadingSeries,
            explorerOpen: s.seriesExplorerOpen,
            homeData: s.seriesHomeData,
            visibleMovies: const <VodItem>[],
            visibleSeries: s.visibleSeries,
            platformFilter: s.seriesPlatformFilter,
            genreFilter: s.seriesGenreFilter,
            decadeFilter: s.seriesDecadeFilter,
            personFilter: s.seriesPersonFilter,
            onlyFavorites: s.seriesOnlyFavorites,
            searchQuery: s.seriesSearchQuery,
            sortMode: s.seriesSortMode,
          );
        }
        return (
          totalInDb: s.moviesTotalCount,
          isHydrating: s.isHydratingVod,
          isLoadingSection: s.isLoadingMovies,
          explorerOpen: s.movieExplorerOpen,
          homeData: s.movieHomeData,
          visibleMovies: s.visibleMovies,
          visibleSeries: const <SeriesSummary>[],
          platformFilter: s.moviePlatformFilter,
          genreFilter: s.movieGenreFilter,
          decadeFilter: s.movieDecadeFilter,
          personFilter: s.moviePersonFilter,
          onlyFavorites: s.movieOnlyFavorites,
          searchQuery: s.movieSearchQuery,
          sortMode: s.movieSortMode,
        );
      }),
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);

    final activeContentEmpty = slice.explorerOpen
        ? (widget.isSeries
            ? slice.visibleSeries.isEmpty
            : slice.visibleMovies.isEmpty)
        : slice.homeData.isEmpty;

    if (slice.isLoadingSection &&
        (slice.totalInDb == 0 || activeContentEmpty)) {
      return Container(
        color: AppColors.canvas,
        alignment: Alignment.center,
        child: const CircularProgressIndicator(
          strokeWidth: 2.2,
          color: AppColors.signalAmber,
        ),
      );
    }

    if (slice.totalInDb == 0) {
      return Container(
        color: AppColors.canvas,
        child: slice.isHydrating
            ? const _HydratingVodState()
            : _EmptyVodState(
                isSeries: widget.isSeries,
                onOpenPlaylists: widget.onOpenPlaylists,
              ),
      );
    }

    final state = ref.read(kromaControllerProvider);
    return Container(
      color: AppColors.canvas,
      child: slice.explorerOpen
          ? _buildUnifiedExplorer(state, ctrl)
          : _buildCinematicHome(state, ctrl),
    );
  }

  // =========================================================================
  // MODE 1: CINEMATIC HOME
  // =========================================================================

  Widget _buildCinematicHome(KromaAppState state, KromaController ctrl) {
    final home = widget.isSeries ? state.seriesHomeData : state.movieHomeData;
    final metrics = VodLayoutMetrics.forViewport(
      MediaQuery.sizeOf(context).width,
      isAndroid: PlatformCapabilities.isAndroid,
    );
    final platforms = orderedPlatformEntries(home.platformCounts);
    final activeDecades = home.decadeCounts.isEmpty
        ? <(String, String, int, int)>[]
        : VodTaxonomy.decades
            .where((d) => (home.decadeCounts[d.$1] ?? 0) > 0)
            .toList();
    final curatedShelves = _getCuratedShelves(home, ctrl);

    final hasLatest = widget.isSeries
        ? home.latestQualitySeries.isNotEmpty
        : home.latestQualityMovies.isNotEmpty;

    // Deterministic vertical shelf order so every ↓ / ↑ lands on index 0 (leftmost item)
    final shelfOrder = <String>[
      if (home.continueWatching.isNotEmpty) 'continue',
      if (hasLatest) 'latest',
      if ((widget.isSeries ? home.topSeries.length : home.topMovies.length) > 0)
        'top25',
      for (final s in curatedShelves) s.id,
      if (platforms.isNotEmpty) 'platforms',
      if (home.genreCards.isNotEmpty) 'genres',
      if (activeDecades.isNotEmpty) 'decades',
      if (home.directorCards.isNotEmpty) 'directors',
      if (home.actorCards.isNotEmpty) 'actors',
    ];

    VoidCallback? moveUpFor(String id) {
      final idx = shelfOrder.indexOf(id);
      if (idx < 0) return null;
      if (idx == 0) {
        return _focusHeroTop;
      }
      return () => _handleFor(shelfOrder[idx - 1]).focusLeftmost();
    }

    VoidCallback? moveDownFor(String id) {
      final idx = shelfOrder.indexOf(id);
      if (idx < 0 || idx + 1 >= shelfOrder.length) return null;
      return () => _handleFor(shelfOrder[idx + 1]).focusLeftmost();
    }

    return CustomScrollView(
      key: PageStorageKey('vod_home_${widget.isSeries ? "series" : "movies"}'),
      controller: _homeScrollCtrl,
      scrollCacheExtent: ScrollCacheExtent.pixels(metrics.verticalCacheExtent),
      slivers: [
        // 1. Full-Bleed Cinema Hero Banner
        SliverToBoxAdapter(
          child: VodHeroBanner(
            isSeries: widget.isSeries,
            topOverlayInset: widget.topOverlayInset,
            primaryCtaFocusNode: _heroPrimaryFocusNode,
            onFocusHeader: widget.onFocusHeader,
            onMoveDown: shelfOrder.isNotEmpty
                ? () => _handleFor(shelfOrder.first).focusLeftmost()
                : null,
            heroMovies: home.heroMovies,
            heroSeries: home.heroSeries,
            onOpenMovieDetail: _openMovieDetail,
            onOpenSeriesDetail: _openSeriesDetail,
            onPlayMovie: (m) => ctrl.playVod(m),
            onToggleMovieFav: (m) => ctrl.toggleVodFavorite(m),
            onToggleSeriesFav: (s) => ctrl.toggleSeriesFavorite(s),
            onEnrichMovie: (m) =>
                ctrl.enrichMovieIfNeeded(m, fetchDetailPlot: true),
            onEnrichSeries: (s) =>
                ctrl.enrichSeriesIfNeeded(s, fetchCastIfMissing: true),
            onOpenExplorerAll: () => widget.isSeries
                ? ctrl.openSeriesExplorer()
                : ctrl.openMovieExplorer(),
            onOpenFavorites: () => widget.isSeries
                ? ctrl.openSeriesExplorer(onlyFavorites: true)
                : ctrl.openMovieExplorer(onlyFavorites: true),
          ),
        ),

        // 2. Continue Watching
        if (home.continueWatching.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Continuar viendo',
              height: PlatformCapabilities.isAndroid ? 204 : 236,
              itemScrollStep: 640,
              focusHandle: _handleFor('continue'),
              onMoveUp: moveUpFor('continue'),
              onMoveDown: moveDownFor('continue'),
              itemCount: home.continueWatching.length,
              itemBuilder: (_, idx) {
                final item = home.continueWatching[idx];
                return ContinueWatchingCard(
                  item: item,
                  onTap: () => ctrl.playVod(item),
                  onPlayFromStart: () =>
                      ctrl.playVod(item, startFromBeginning: true),
                  onMoreInfo: () async {
                    if (item.contentType == MediaContentType.series) {
                      final summary = await ctrl.resolveSeriesForVodItem(item);
                      if (mounted) _openSeriesDetail(summary);
                    } else {
                      _openMovieDetail(item);
                    }
                  },
                  onRemove: () => ctrl.removeFromContinueWatching(item),
                  onNeedMetadata: () =>
                      ctrl.enrichContinueWatchingItemIfNeeded(item),
                );
              },
            ),
          ),

        // 2b. Latest Quality Releases ("Últimas novedades")
        if (hasLatest)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              key: const Key('vod_latest_quality_shelf'),
              title: 'Últimas novedades',
              eyebrowTag: 'Estrenos destacados',
              badgeText: _latestQualityBadgeText(home),
              height: metrics.shelfHeight,
              itemScrollStep: metrics.shelfCardWidth * 3.2,
              focusHandle: _handleFor('latest'),
              onMoveUp: moveUpFor('latest'),
              onMoveDown: moveDownFor('latest'),
              itemCount: widget.isSeries
                  ? home.latestQualitySeries.length
                  : home.latestQualityMovies.length,
              itemBuilder: (_, idx) {
                if (widget.isSeries) {
                  final s = home.latestQualitySeries[idx];
                  return VodPosterCard(
                    title: s.seriesName,
                    logoUrl: VodDetailLogic.titleLogoUrl(s.imdbId),
                    posterUrl: s.posterUrl,
                    backdropUrl: s.backdropUrl,
                    plot: s.plot,
                    genres: s.genres ??
                        (s.canonicalGenre != 'Otros'
                            ? s.canonicalGenre
                            : null),
                    year: s.year,
                    rating: VodTaxonomy.effectiveQualityRating(
                      s.rating,
                      s.imdbRating,
                      s.tmdbRating,
                    ),
                    metadataFetched: s.metadataFetched &&
                        (s.castNames != null && s.castNames!.isNotEmpty) &&
                        !MediaMetadataService.needsSpanishLocalization(
                          plot: s.plot,
                          genres: s.genres,
                        ),
                    topCenterPill: s.seasonCount > 1
                        ? '${s.seasonCount} temp.'
                        : null,
                    subtitleExtra: s.platform != 'Otros' ? s.platform : null,
                    isFavorite: s.isFavorite,
                    collapsedWidth: metrics.shelfCardWidth,
                    expandedWidth:
                        (metrics.shelfCardWidth * 2.02).clamp(310.0, 360.0),
                    onTap: () => _openSeriesDetail(s),
                    onToggleFavorite: () => ctrl.toggleSeriesFavorite(s),
                    onNeedMetadata: () => ctrl.enrichSeriesIfNeeded(
                      s,
                      fetchCastIfMissing: true,
                    ),
                  );
                }
                final m = home.latestQualityMovies[idx];
                final qBadge = ChannelNameNormalizer.extractBadgeFromName(
                  m.title,
                );
                return VodPosterCard(
                  title: m.cleanTitle,
                  logoUrl: VodDetailLogic.titleLogoUrl(m.imdbId),
                  posterUrl: m.posterUrl,
                  backdropUrl: m.backdropUrl,
                  plot: m.plot,
                  genres: m.genres ??
                      (m.canonicalGenre != 'Otros' ? m.canonicalGenre : null),
                  year: m.year,
                  rating: VodTaxonomy.effectiveQualityRating(
                    m.rating,
                    m.imdbRating,
                    m.tmdbRating,
                  ),
                  metadataFetched: m.metadataFetched &&
                      (m.castNames != null && m.castNames!.isNotEmpty) &&
                      !MediaMetadataService.needsSpanishLocalization(
                        plot: m.plot,
                        genres: m.genres,
                      ),
                  topCenterPill: qBadge,
                  subtitleExtra: m.platform != 'Otros' ? m.platform : null,
                  watchProgress: m.watchProgress,
                  isFavorite: m.isFavorite,
                  collapsedWidth: metrics.shelfCardWidth,
                  expandedWidth:
                      (metrics.shelfCardWidth * 2.02).clamp(310.0, 360.0),
                  onTap: () => _openMovieDetail(m),
                  onToggleFavorite: () => ctrl.toggleVodFavorite(m),
                  onNeedMetadata: () => ctrl.enrichMovieIfNeeded(m),
                );
              },
            ),
          ),

        // 3. Daily Rotating Top 25 (Netflix-inspired outlined rank numerals)
        SliverToBoxAdapter(
          child: widget.isSeries
              ? NuvioHorizontalShelf(
                  title: 'Top 25 series de hoy',
                  badgeText: 'Lo más destacado del día',
                  height: metrics.shelfHeight,
                  bottomPadding: 22,
                  ensureVisibleAlignment: 0.22,
                  itemScrollStep: metrics.shelfCardWidth * 3.2,
                  focusHandle: _handleFor('top25'),
                  onMoveUp: moveUpFor('top25'),
                  onMoveDown: moveDownFor('top25'),
                  itemCount: home.topSeries.length,
                  itemBuilder: (_, idx) {
                    final s = home.topSeries[idx];
                    return RankedPosterCard(
                      rank: idx + 1,
                      posterCard: VodPosterCard(
                        title: s.seriesName,
                        logoUrl: VodDetailLogic.titleLogoUrl(s.imdbId),
                        posterUrl: s.posterUrl,
                        backdropUrl: s.backdropUrl,
                        plot: s.plot,
                        genres: s.genres ??
                            (s.canonicalGenre != 'Otros'
                                ? s.canonicalGenre
                                : null),
                        year: s.year,
                        rating: s.rating,
                        metadataFetched: s.metadataFetched &&
                            (s.castNames != null && s.castNames!.isNotEmpty) &&
                            !MediaMetadataService.needsSpanishLocalization(
                              plot: s.plot,
                              genres: s.genres,
                            ),
                        topCenterPill: s.seasonCount > 1
                            ? '${s.seasonCount} temp.'
                            : null,
                        subtitleExtra:
                            s.platform != 'Otros' ? s.platform : null,
                        isFavorite: s.isFavorite,
                        collapsedWidth: metrics.shelfCardWidth,
                        expandedWidth:
                            (metrics.shelfCardWidth * 2.02).clamp(310.0, 360.0),
                        onTap: () => _openSeriesDetail(s),
                        onToggleFavorite: () => ctrl.toggleSeriesFavorite(s),
                        onNeedMetadata: () => ctrl.enrichSeriesIfNeeded(
                          s,
                          fetchCastIfMissing: true,
                        ),
                      ),
                    );
                  },
                )
              : NuvioHorizontalShelf(
                  title: 'Top 25 películas de hoy',
                  badgeText: 'Lo más destacado del día',
                  height: metrics.shelfHeight,
                  bottomPadding: 22,
                  ensureVisibleAlignment: 0.22,
                  itemScrollStep: metrics.shelfCardWidth * 3.2,
                  focusHandle: _handleFor('top25'),
                  onMoveUp: moveUpFor('top25'),
                  onMoveDown: moveDownFor('top25'),
                  itemCount: home.topMovies.length,
                  itemBuilder: (_, idx) {
                    final m = home.topMovies[idx];
                    return RankedPosterCard(
                      rank: idx + 1,
                      posterCard: VodPosterCard(
                        title: m.cleanTitle,
                        logoUrl: VodDetailLogic.titleLogoUrl(m.imdbId),
                        posterUrl: m.posterUrl,
                        backdropUrl: m.backdropUrl,
                        plot: m.plot,
                        genres: m.genres ??
                            (m.canonicalGenre != 'Otros'
                                ? m.canonicalGenre
                                : null),
                        year: m.year,
                        rating: m.rating,
                        metadataFetched: m.metadataFetched &&
                            (m.castNames != null && m.castNames!.isNotEmpty) &&
                            !MediaMetadataService.needsSpanishLocalization(
                              plot: m.plot,
                              genres: m.genres,
                            ),
                        subtitleExtra:
                            m.platform != 'Otros' ? m.platform : null,
                        watchProgress: m.watchProgress,
                        isFavorite: m.isFavorite,
                        collapsedWidth: metrics.shelfCardWidth,
                        expandedWidth:
                            (metrics.shelfCardWidth * 2.02).clamp(310.0, 360.0),
                        onTap: () => _openMovieDetail(m),
                        onToggleFavorite: () => ctrl.toggleVodFavorite(m),
                        onNeedMetadata: () => ctrl.enrichMovieIfNeeded(m),
                      ),
                    );
                  },
                ),
        ),

        // 4. Playful Editorial Mood & Discovery Shelves (rotating daily/weekly with varied styles)
        ...curatedShelves.map(
          (shelf) {
            final isLandscape = shelf.style == _CuratedShelfStyle.landscape;
            final isSpotlight = shelf.style == _CuratedShelfStyle.spotlight;
            final shelfHeight = isLandscape
                ? (PlatformCapabilities.isAndroid ? 174.0 : 205.0)
                : metrics.shelfHeight;

            return SliverToBoxAdapter(
              child: NuvioHorizontalShelf(
                title: shelf.title,
                badgeText: shelf.subtitle,
                eyebrowTag: shelf.eyebrowTag,
                spotlightSurface: isSpotlight,
                height: shelfHeight,
                itemScrollStep: isLandscape ? 640 : metrics.shelfCardWidth * 3.2,
                focusHandle: _handleFor(shelf.id),
                onMoveUp: moveUpFor(shelf.id),
                onMoveDown: moveDownFor(shelf.id),
                itemCount: shelf.isSeries
                    ? shelf.series.length
                    : shelf.movies.length,
                itemBuilder: (_, idx) {
                  if (shelf.isSeries) {
                    final s = shelf.series[idx];
                    if (isLandscape) {
                      return LandscapeShowcaseCard(
                        title: s.seriesName,
                        logoUrl: VodDetailLogic.titleLogoUrl(s.imdbId),
                        backdropUrl: s.backdropUrl,
                        posterUrl: s.posterUrl,
                        year: s.year,
                        rating: s.rating,
                        subtitle: s.genres ??
                            (s.canonicalGenre != 'Otros'
                                ? s.canonicalGenre
                                : null),
                        plot: s.plot,
                        isFavorite: s.isFavorite,
                        metadataFetched: s.metadataFetched &&
                            !MediaMetadataService.needsSpanishLocalization(
                              plot: s.plot,
                              genres: s.genres,
                            ),
                        width: PlatformCapabilities.isAndroid ? 308 : 364,
                        onTap: () => _openSeriesDetail(s),
                        onToggleFavorite: () => ctrl.toggleSeriesFavorite(s),
                        onNeedMetadata: () => ctrl.enrichSeriesIfNeeded(s),
                      );
                    }
                    return VodPosterCard(
                      title: s.seriesName,
                      logoUrl: VodDetailLogic.titleLogoUrl(s.imdbId),
                      posterUrl: s.posterUrl,
                      backdropUrl: s.backdropUrl,
                      plot: s.plot,
                      genres: s.genres ??
                          (s.canonicalGenre != 'Otros'
                              ? s.canonicalGenre
                              : null),
                      year: s.year,
                      rating: s.rating,
                      metadataFetched: s.metadataFetched &&
                          !MediaMetadataService.needsSpanishLocalization(
                            plot: s.plot,
                            genres: s.genres,
                          ),
                      topCenterPill: s.seasonCount > 1
                          ? '${s.seasonCount} temp.'
                          : null,
                      subtitleExtra: s.platform != 'Otros' ? s.platform : null,
                      isFavorite: s.isFavorite,
                      collapsedWidth: metrics.shelfCardWidth,
                      expandedWidth:
                          (metrics.shelfCardWidth * 2.02).clamp(310.0, 360.0),
                      onTap: () => _openSeriesDetail(s),
                      onToggleFavorite: () => ctrl.toggleSeriesFavorite(s),
                      onNeedMetadata: () => ctrl.enrichSeriesIfNeeded(s),
                    );
                  } else {
                    final m = shelf.movies[idx];
                    if (isLandscape) {
                      return LandscapeShowcaseCard(
                        title: m.cleanTitle,
                        logoUrl: VodDetailLogic.titleLogoUrl(m.imdbId),
                        backdropUrl: m.backdropUrl,
                        posterUrl: m.posterUrl,
                        year: m.year,
                        rating: m.rating,
                        subtitle: m.genres ??
                            (m.canonicalGenre != 'Otros'
                                ? m.canonicalGenre
                                : null),
                        plot: m.plot,
                        isFavorite: m.isFavorite,
                        metadataFetched: m.metadataFetched &&
                            !MediaMetadataService.needsSpanishLocalization(
                              plot: m.plot,
                              genres: m.genres,
                            ),
                        width: PlatformCapabilities.isAndroid ? 308 : 364,
                        onTap: () => _openMovieDetail(m),
                        onToggleFavorite: () => ctrl.toggleVodFavorite(m),
                        onNeedMetadata: () => ctrl.enrichMovieIfNeeded(m),
                      );
                    }
                    final qBadge = ChannelNameNormalizer.extractBadgeFromName(
                      m.title,
                    );
                    return VodPosterCard(
                      title: m.cleanTitle,
                      logoUrl: VodDetailLogic.titleLogoUrl(m.imdbId),
                      posterUrl: m.posterUrl,
                      backdropUrl: m.backdropUrl,
                      plot: m.plot,
                      genres: m.genres ??
                          (m.canonicalGenre != 'Otros'
                              ? m.canonicalGenre
                              : null),
                      year: m.year,
                      rating: m.rating,
                      metadataFetched: m.metadataFetched &&
                          !MediaMetadataService.needsSpanishLocalization(
                            plot: m.plot,
                            genres: m.genres,
                          ),
                      topCenterPill: qBadge,
                      subtitleExtra: m.platform != 'Otros' ? m.platform : null,
                      watchProgress: m.watchProgress,
                      isFavorite: m.isFavorite,
                      collapsedWidth: metrics.shelfCardWidth,
                      expandedWidth:
                          (metrics.shelfCardWidth * 2.02).clamp(310.0, 360.0),
                      onTap: () => _openMovieDetail(m),
                      onToggleFavorite: () => ctrl.toggleVodFavorite(m),
                      onNeedMetadata: () => ctrl.enrichMovieIfNeeded(m),
                    );
                  }
                },
              ),
            );
          },
        ),

        // 5. Explore by Platform, Genre, Decade & People (proportioned to match larger cards)
        if (platforms.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Plataformas',
              height: PlatformCapabilities.isAndroid ? 122 : 138,
              itemScrollStep: 560,
              focusHandle: _handleFor('platforms'),
              onMoveUp: moveUpFor('platforms'),
              onMoveDown: moveDownFor('platforms'),
              itemCount: platforms.length,
              itemBuilder: (_, idx) {
                final entry = platforms[idx];
                return StreamingPlatformCard(
                  platform: entry.key,
                  count: entry.value,
                  onTap: () => widget.isSeries
                      ? ctrl.openSeriesExplorer(platform: entry.key)
                      : ctrl.openMovieExplorer(platform: entry.key),
                );
              },
            ),
          ),

        if (home.genreCards.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Explorar por género',
              height: PlatformCapabilities.isAndroid ? 132 : 150,
              itemScrollStep: 560,
              focusHandle: _handleFor('genres'),
              onMoveUp: moveUpFor('genres'),
              onMoveDown: moveDownFor('genres'),
              itemCount: home.genreCards.length,
              itemBuilder: (_, idx) {
                final card = home.genreCards[idx];
                return UnifiedGenreCard(
                  card: card,
                  onTap: () => widget.isSeries
                      ? ctrl.openSeriesExplorer(genre: card.genre)
                      : ctrl.openMovieExplorer(genre: card.genre),
                );
              },
            ),
          ),

        if (activeDecades.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Viaje por décadas',
              height: PlatformCapabilities.isAndroid ? 122 : 138,
              itemScrollStep: 520,
              focusHandle: _handleFor('decades'),
              onMoveUp: moveUpFor('decades'),
              onMoveDown: moveDownFor('decades'),
              itemCount: activeDecades.length,
              itemBuilder: (_, idx) {
                final d = activeDecades[idx];
                return DecadeShelfCard(
                  decadeId: d.$1,
                  label: d.$2,
                  count: home.decadeCounts[d.$1] ?? 0,
                  onTap: () => widget.isSeries
                      ? ctrl.openSeriesExplorer(decadeId: d.$1)
                      : ctrl.openMovieExplorer(decadeId: d.$1),
                );
              },
            ),
          ),

        if (home.directorCards.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Directores',
              height: PlatformCapabilities.isAndroid ? 126 : 142,
              itemScrollStep: 540,
              focusHandle: _handleFor('directors'),
              onMoveUp: moveUpFor('directors'),
              onMoveDown: moveDownFor('directors'),
              itemCount: home.directorCards.length,
              itemBuilder: (_, idx) {
                final p = home.directorCards[idx];
                return PersonShelfCardTile(
                  person: p,
                  onTap: () => widget.isSeries
                      ? ctrl.openSeriesExplorer(person: p.name)
                      : ctrl.openMovieExplorer(person: p.name),
                );
              },
            ),
          ),

        if (home.actorCards.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Actores',
              height: PlatformCapabilities.isAndroid ? 126 : 142,
              itemScrollStep: 540,
              focusHandle: _handleFor('actors'),
              onMoveUp: moveUpFor('actors'),
              onMoveDown: moveDownFor('actors'),
              itemCount: home.actorCards.length,
              itemBuilder: (_, idx) {
                final p = home.actorCards[idx];
                return PersonShelfCardTile(
                  person: p,
                  onTap: () => widget.isSeries
                      ? ctrl.openSeriesExplorer(person: p.name)
                      : ctrl.openMovieExplorer(person: p.name),
                );
              },
            ),
          ),

        const SliverToBoxAdapter(child: SizedBox(height: 44)),
      ],
    );
  }

  String _latestQualityBadgeText(VodHomeData home) {
    if (!widget.isSeries) {
      return 'Estrenos populares · Nota ≥ 6.5';
    }
    final hasBelowPrimary = home.latestQualitySeries.any((s) {
      final r = VodTaxonomy.effectiveQualityRating(
        s.rating,
        s.imdbRating,
        s.tmdbRating,
      );
      return r != null && r < VodTaxonomy.latestSeriesMinRating;
    });
    return hasBelowPrimary
        ? 'Estrenos populares · Nota ≥ 6.5'
        : 'Estrenos populares · Nota ≥ 7.0';
  }

  int _dailySeed(int salt) {
    final now = DateTime.now();
    return now.year * 10000 + now.month * 100 + now.day + salt * 97;
  }

  int _weeklySeed(int salt) {
    final now = DateTime.now();
    final weekOfYear = (now.difference(DateTime(now.year, 1, 1)).inDays ~/ 7);
    return now.year * 100 + weekOfYear + salt * 53;
  }

  List<T> _seededPick<T>(List<T> source, int seed, {int limit = 18}) {
    if (source.isEmpty) return const [];
    final copy = List<T>.from(source);
    var state = seed & 0x7fffffff;
    for (var i = copy.length - 1; i > 0; i--) {
      state = (state * 1103515245 + 12345) & 0x7fffffff;
      final j = state % (i + 1);
      final tmp = copy[i];
      copy[i] = copy[j];
      copy[j] = tmp;
    }
    return copy.take(limit).toList();
  }

  List<T> _dailyPick<T>(List<T> source, int salt, {int limit = 18}) =>
      _seededPick(source, _dailySeed(salt), limit: limit);

  bool _matchesAnyGenre(String? genres, String canonical, Set<String> targets) {
    final c = canonical.toLowerCase();
    for (final t in targets) {
      if (c.contains(t)) return true;
    }
    if (genres != null && genres.isNotEmpty) {
      final g = genres.toLowerCase();
      for (final t in targets) {
        if (g.contains(t)) return true;
      }
    }
    return false;
  }

  /// Picks a rotating subset of 5 varied shelves per day/week and assigns
  /// contrasting visual rhythms (landscape -> spotlight -> poster -> landscape -> poster).
  List<_CuratedShelf> _selectRotatingShelves(
    List<_CuratedShelf> candidates, {
    required int seedSalt,
    int maxShelves = 5,
  }) {
    if (candidates.isEmpty) return const [];
    final rotated = _seededPick(
      candidates,
      _dailySeed(seedSalt),
      limit: maxShelves,
    );
    const rhythm = <_CuratedShelfStyle>[
      _CuratedShelfStyle.landscape,
      _CuratedShelfStyle.spotlight,
      _CuratedShelfStyle.poster,
      _CuratedShelfStyle.landscape,
      _CuratedShelfStyle.poster,
    ];
    final result = <_CuratedShelf>[];
    for (var i = 0; i < rotated.length; i++) {
      final s = rotated[i];
      final style = rhythm[i % rhythm.length];
      final eyebrow = style == _CuratedShelfStyle.spotlight
          ? (s.eyebrowTag ?? 'Selección de la semana')
          : null;
      result.add(
        s.isSeries
            ? _CuratedShelf.series(
                id: s.id,
                title: s.title,
                subtitle: s.subtitle,
                eyebrowTag: eyebrow,
                style: style,
                series: s.series,
              )
            : _CuratedShelf.movies(
                id: s.id,
                title: s.title,
                subtitle: s.subtitle,
                eyebrowTag: eyebrow,
                style: style,
                movies: s.movies,
              ),
      );
    }
    return result;
  }

  List<_CuratedShelf> _buildCuratedMovieShelves(
    VodHomeData home,
    KromaController ctrl,
  ) {
    final seen = <String>{};
    final pool = <VodItem>[];
    for (final m in home.topMovies) {
      final k = m.cleanTitle.toLowerCase();
      if (seen.add(k)) pool.add(m);
    }
    for (final list in home.movieGenreRows.values) {
      for (final m in list) {
        final k = m.cleanTitle.toLowerCase();
        if (seen.add(k)) pool.add(m);
      }
    }
    if (pool.isEmpty) return const [];

    final top10Keys = home.topMovies
        .take(10)
        .map((m) => m.cleanTitle.toLowerCase())
        .toSet();
    final curYear = DateTime.now().year;
    final candidates = <_CuratedShelf>[];

    void addIfEnough(
      String id,
      String title,
      String subtitle,
      List<VodItem> items,
      int salt, {
      String? eyebrowTag,
      bool weekly = false,
    }) {
      if (items.length < 4) return;
      candidates.add(
        _CuratedShelf.movies(
          id: id,
          title: title,
          subtitle: subtitle,
          eyebrowTag: eyebrowTag,
          movies: weekly
              ? _seededPick(items, _weeklySeed(salt))
              : _dailyPick(items, salt),
        ),
      );
    }

    addIfEnough(
      'mood_adrenaline',
      'Acción y adrenalina',
      '',
      pool
          .where(
            (m) => _matchesAnyGenre(
              m.genres,
              m.canonicalGenre,
              _movieAdrenalineGenres,
            ),
          )
          .toList(),
      1,
    );

    addIfEnough(
      'mood_gems',
      'Joyas mejor valoradas',
      '',
      pool
          .where(
            (m) =>
                (m.rating ?? 0) >= 7.2 &&
                !top10Keys.contains(m.cleanTitle.toLowerCase()),
          )
          .toList(),
      2,
      weekly: true,
    );

    addIfEnough(
      'mood_feelgood',
      'Comedia y buen rollo',
      '',
      pool
          .where(
            (m) => _matchesAnyGenre(
              m.genres,
              m.canonicalGenre,
              _feelGoodGenres,
            ),
          )
          .toList(),
      3,
    );

    if (home.latestQualityMovies.isEmpty) {
      addIfEnough(
        'mood_fresh',
        'Estrenos recientes',
        '',
        pool.where((m) => m.year != null && m.year! >= curYear - 2).toList(),
        4,
      );
    }

    addIfEnough(
      'mood_dark',
      'Misterio y terror',
      '',
      pool
          .where(
            (m) => _matchesAnyGenre(
              m.genres,
              m.canonicalGenre,
              _movieDarkGenres,
            ),
          )
          .toList(),
      5,
    );

    addIfEnough(
      'mood_classics',
      'Clásicos imprescindibles',
      '',
      pool.where((m) => m.year != null && m.year! <= 2009).toList(),
      6,
      weekly: true,
    );

    addIfEnough(
      'mood_stories',
      'Grandes dramas',
      '',
      pool
          .where(
            (m) => _matchesAnyGenre(
              m.genres,
              m.canonicalGenre,
              _movieStoriesGenres,
            ),
          )
          .toList(),
      7,
    );

    addIfEnough(
      'mood_90s2000s',
      'Cine de los 90 y 2000',
      '',
      pool
          .where((m) => m.year != null && m.year! >= 1990 && m.year! <= 2009)
          .toList(),
      8,
      weekly: true,
    );

    addIfEnough(
      'mood_mindbender',
      'Ciencia ficción y suspense',
      '',
      pool
          .where(
            (m) =>
                (m.rating ?? 0) >= 6.8 &&
                _matchesAnyGenre(
                  m.genres,
                  m.canonicalGenre,
                  _movieMindbenderGenres,
                ),
          )
          .toList(),
      9,
    );

    return _selectRotatingShelves(candidates, seedSalt: 101);
  }

  List<_CuratedShelf> _buildCuratedSeriesShelves(
    VodHomeData home,
    KromaController ctrl,
  ) {
    final seen = <String>{};
    final pool = <SeriesSummary>[];
    for (final s in home.topSeries) {
      final k = s.seriesName.toLowerCase();
      if (seen.add(k)) pool.add(s);
    }
    for (final list in home.seriesGenreRows.values) {
      for (final s in list) {
        final k = s.seriesName.toLowerCase();
        if (seen.add(k)) pool.add(s);
      }
    }
    if (pool.isEmpty) return const [];

    final top10Keys = home.topSeries
        .take(10)
        .map((s) => s.seriesName.toLowerCase())
        .toSet();
    final curYear = DateTime.now().year;
    final candidates = <_CuratedShelf>[];

    void addIfEnough(
      String id,
      String title,
      String subtitle,
      List<SeriesSummary> items,
      int salt, {
      String? eyebrowTag,
      bool weekly = false,
    }) {
      if (items.length < 4) return;
      candidates.add(
        _CuratedShelf.series(
          id: id,
          title: title,
          subtitle: subtitle,
          eyebrowTag: eyebrowTag,
          series: weekly
              ? _seededPick(items, _weeklySeed(salt))
              : _dailyPick(items, salt),
        ),
      );
    }

    addIfEnough(
      'mood_express',
      'Miniseries y 1 temporada',
      '',
      pool.where((s) => s.seasonCount <= 1).toList(),
      11,
      weekly: true,
    );

    addIfEnough(
      'mood_longrun',
      'Series largas',
      '',
      pool.where((s) => s.seasonCount >= 3).toList(),
      12,
      weekly: true,
    );

    addIfEnough(
      'mood_thriller',
      'Thriller y crimen',
      '',
      pool
          .where(
            (s) => _matchesAnyGenre(
              s.genres,
              s.canonicalGenre,
              _seriesThrillerGenres,
            ),
          )
          .toList(),
      13,
    );

    addIfEnough(
      'mood_light',
      'Comedia y animación',
      '',
      pool
          .where(
            (s) => _matchesAnyGenre(
              s.genres,
              s.canonicalGenre,
              _feelGoodGenres,
            ),
          )
          .toList(),
      14,
    );

    if (home.latestQualitySeries.isEmpty) {
      addIfEnough(
        'mood_fresh_series',
        'Estrenos recientes',
        '',
        pool.where((s) => s.year != null && s.year! >= curYear - 2).toList(),
        15,
      );
    }

    addIfEnough(
      'mood_gems_series',
      'Joyas mejor valoradas',
      '',
      pool
          .where(
            (s) =>
                (s.rating ?? 0) >= 7.2 &&
                !top10Keys.contains(s.seriesName.toLowerCase()),
          )
          .toList(),
      16,
      weekly: true,
    );

    addIfEnough(
      'mood_worlds',
      'Fantasía y ciencia ficción',
      '',
      pool
          .where(
            (s) => _matchesAnyGenre(
              s.genres,
              s.canonicalGenre,
              _seriesWorldsGenres,
            ),
          )
          .toList(),
      17,
    );

    return _selectRotatingShelves(candidates, seedSalt: 202);
  }

  // =========================================================================
  // MODE 2: UNIFIED CROSS-PLATFORM EXPLORER (borderless inline filter strip)
  // =========================================================================

  Widget _buildUnifiedExplorer(KromaAppState state, KromaController ctrl) {
    final home = widget.isSeries ? state.seriesHomeData : state.movieHomeData;
    final metrics = VodLayoutMetrics.forViewport(
      MediaQuery.sizeOf(context).width,
      isAndroid: PlatformCapabilities.isAndroid,
    );
    final selectedPlatform = widget.isSeries
        ? state.seriesPlatformFilter
        : state.moviePlatformFilter;
    final selectedGenre =
        widget.isSeries ? state.seriesGenreFilter : state.movieGenreFilter;
    final selectedDecade =
        widget.isSeries ? state.seriesDecadeFilter : state.movieDecadeFilter;
    final selectedPerson =
        widget.isSeries ? state.seriesPersonFilter : state.moviePersonFilter;
    final onlyFav =
        widget.isSeries ? state.seriesOnlyFavorites : state.movieOnlyFavorites;
    final sortMode =
        widget.isSeries ? state.seriesSortMode : state.movieSortMode;
    final searchQuery =
        widget.isSeries ? state.seriesSearchQuery : state.movieSearchQuery;

    final availablePlatforms =
        orderedPlatformEntries(home.platformCounts).map((e) => e.key).toList();
    final availableGenres = home.genreCards.map((g) => g.genre).toList();
    final availableDecades = VodTaxonomy.decades
        .where((d) => (home.decadeCounts[d.$1] ?? 0) > 0)
        .toList();
    final availablePeople = <PersonShelfCard>[
      ...home.directorCards,
      ...home.actorCards,
    ];

    final hasAnyFilter = selectedPlatform != null ||
        selectedGenre != null ||
        selectedDecade != null ||
        selectedPerson != null ||
        onlyFav ||
        searchQuery.isNotEmpty;

    final count = widget.isSeries
        ? state.visibleSeries.length
        : state.visibleMovies.length;

    final titleParts = <String>[
      widget.isSeries ? 'Series' : 'Películas',
      ?selectedPlatform,
      ?selectedGenre,
      if (selectedDecade != null)
        VodTaxonomy.decades
                .where((d) => d.$1 == selectedDecade)
                .firstOrNull
                ?.$2 ??
            selectedDecade,
      ?selectedPerson,
      if (onlyFav) 'Favoritos',
    ];

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(28, 16, 28, 14),
          decoration: const BoxDecoration(
            color: AppColors.canvas,
            border: Border(bottom: BorderSide(color: AppColors.hairline)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (_, event) {
                  if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
                      event.logicalKey == LogicalKeyboardKey.arrowUp &&
                      widget.onFocusHeader != null) {
                    widget.onFocusHeader!();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: Row(
                  children: [
                  TextButton.icon(
                    onPressed: () => widget.isSeries
                        ? ctrl.closeSeriesExplorer()
                        : ctrl.closeMovieExplorer(),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.inkSecondary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                    ),
                    icon: const Icon(Icons.arrow_back_rounded, size: 17),
                    label: const Text(
                      'Inicio',
                      style: TextStyle(fontWeight: FontWeight.w500),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: Text(
                            titleParts.join('  /  '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          '$count',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            fontFeatures: [FontFeature.tabularFigures()],
                            color: AppColors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 260,
                    child: TvTextField(
                      controller: _explorerSearchCtrl,
                      labelText: widget.isSeries
                          ? 'Buscar series'
                          : 'Buscar películas',
                      hintText: 'Título, actor o director',
                      onChanged: _onSearchChanged,
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        size: 16,
                        color: AppColors.inkMuted,
                      ),
                      suffixIcon: _explorerSearchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close, size: 15),
                              onPressed: () {
                                _explorerSearchCtrl.clear();
                                _onSearchChanged('');
                              },
                            )
                          : null,
                    ),
                  ),
                ],
                ),
              ),
              const SizedBox(height: 12),

              // Borderless inline filter controls (soft tint only when active or focused)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _FilterDropdownControl<String>(
                    label: selectedPlatform ?? 'Plataforma',
                    active: selectedPlatform != null,
                    items: [
                      const PopupMenuItem<String>(
                        value: _kAllFilterSentinel,
                        child: Text('Todas las plataformas'),
                      ),
                      ...availablePlatforms.map(
                        (p) => PopupMenuItem<String>(value: p, child: Text(p)),
                      ),
                    ],
                    onSelected: (val) {
                      final clear = val == _kAllFilterSentinel;
                      if (widget.isSeries) {
                        ctrl.updateSeriesExplorerFilters(
                          platform: clear ? null : val,
                          clearPlatform: clear,
                        );
                      } else {
                        ctrl.updateMovieExplorerFilters(
                          platform: clear ? null : val,
                          clearPlatform: clear,
                        );
                      }
                    },
                  ),
                  _FilterDropdownControl<String>(
                    label: selectedGenre ?? 'Género',
                    active: selectedGenre != null,
                    items: [
                      const PopupMenuItem<String>(
                        value: _kAllFilterSentinel,
                        child: Text('Todos los géneros'),
                      ),
                      ...availableGenres.map(
                        (g) => PopupMenuItem<String>(value: g, child: Text(g)),
                      ),
                    ],
                    onSelected: (val) {
                      final clear = val == _kAllFilterSentinel;
                      if (widget.isSeries) {
                        ctrl.updateSeriesExplorerFilters(
                          genre: clear ? null : val,
                          clearGenre: clear,
                        );
                      } else {
                        ctrl.updateMovieExplorerFilters(
                          genre: clear ? null : val,
                          clearGenre: clear,
                        );
                      }
                    },
                  ),
                  _FilterDropdownControl<String>(
                    label: selectedDecade != null
                        ? (VodTaxonomy.decades
                                .where((d) => d.$1 == selectedDecade)
                                .firstOrNull
                                ?.$2 ??
                            selectedDecade)
                        : 'Década',
                    active: selectedDecade != null,
                    items: [
                      const PopupMenuItem<String>(
                        value: _kAllFilterSentinel,
                        child: Text('Todas las décadas'),
                      ),
                      ...availableDecades.map(
                        (d) => PopupMenuItem<String>(
                          value: d.$1,
                          child: Text(d.$2),
                        ),
                      ),
                    ],
                    onSelected: (val) {
                      final clear = val == _kAllFilterSentinel;
                      if (widget.isSeries) {
                        ctrl.updateSeriesExplorerFilters(
                          decadeId: clear ? null : val,
                          clearDecade: clear,
                        );
                      } else {
                        ctrl.updateMovieExplorerFilters(
                          decadeId: clear ? null : val,
                          clearDecade: clear,
                        );
                      }
                    },
                  ),
                  if (availablePeople.isNotEmpty || selectedPerson != null)
                    _FilterDropdownControl<String>(
                      label: selectedPerson ?? 'Reparto / Dirección',
                      active: selectedPerson != null,
                      items: [
                        const PopupMenuItem<String>(
                          value: _kAllFilterSentinel,
                          child: Text('Todos los actores y directores'),
                        ),
                        ...availablePeople.take(70).map(
                          (p) => PopupMenuItem<String>(
                            value: p.name,
                            child: Text(
                              '${p.name} (${p.isDirector ? "Dir." : "Reparto"} · ${p.count})',
                            ),
                          ),
                        ),
                      ],
                      onSelected: (val) {
                        final clear = val == _kAllFilterSentinel;
                        if (widget.isSeries) {
                          ctrl.updateSeriesExplorerFilters(
                            person: clear ? null : val,
                            clearPerson: clear,
                          );
                        } else {
                          ctrl.updateMovieExplorerFilters(
                            person: clear ? null : val,
                            clearPerson: clear,
                          );
                        }
                      },
                    ),
                  TvFocusable(
                    onTap: () {
                      if (widget.isSeries) {
                        ctrl.updateSeriesExplorerFilters(
                          onlyFavorites: !onlyFav,
                        );
                      } else {
                        ctrl.updateMovieExplorerFilters(
                          onlyFavorites: !onlyFav,
                        );
                      }
                    },
                    builder: (context, highlighted, focused) =>
                        AnimatedContainer(
                      duration: const Duration(milliseconds: 110),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: focused
                            ? AppColors.surfaceLift
                            : (onlyFav
                                ? AppColors.onAirRed.withValues(alpha: 0.14)
                                : (highlighted
                                    ? AppColors.ink.withValues(alpha: 0.06)
                                    : Colors.transparent)),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: focused
                              ? AppColors.focusRing
                              : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            onlyFav
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 14,
                            color: onlyFav
                                ? AppColors.onAirRed
                                : AppColors.inkSecondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Favoritos',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight:
                                  onlyFav ? FontWeight.w600 : FontWeight.w500,
                              color: (onlyFav || highlighted || focused)
                                  ? AppColors.ink
                                  : AppColors.inkSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  _FilterDropdownControl<VodSortMode>(
                    label: sortMode.label,
                    active: false,
                    leadingIcon: Icons.sort_rounded,
                    items: VodSortMode.values
                        .map(
                          (m) => PopupMenuItem<VodSortMode>(
                            value: m,
                            child: Text(m.label),
                          ),
                        )
                        .toList(),
                    onSelected: (m) => widget.isSeries
                        ? ctrl.setSeriesSortMode(m)
                        : ctrl.setMovieSortMode(m),
                  ),
                  if (hasAnyFilter)
                    TextButton(
                      onPressed: () {
                        _explorerSearchCtrl.clear();
                        if (widget.isSeries) {
                          ctrl.openSeriesExplorer();
                        } else {
                          ctrl.openMovieExplorer();
                        }
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.signalAmber,
                      ),
                      child: const Text('Limpiar filtros'),
                    ),
                ],
              ),
            ],
          ),
        ),

        // Unified Poster Grid
        Expanded(
          child: count == 0
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'No hay títulos que coincidan con estos filtros.',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: AppColors.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextButton(
                        onPressed: () {
                          _explorerSearchCtrl.clear();
                          if (widget.isSeries) {
                            ctrl.openSeriesExplorer();
                          } else {
                            ctrl.openMovieExplorer();
                          }
                        },
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.ink,
                        ),
                        child: const Text('Restablecer filtros'),
                      ),
                    ],
                  ),
                )
              : GridView.builder(
                  scrollCacheExtent:
                      ScrollCacheExtent.pixels(metrics.gridCacheExtent),
                  padding: EdgeInsets.fromLTRB(
                    metrics.horizontalPadding,
                    18,
                    metrics.horizontalPadding,
                    36,
                  ),
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: metrics.maxCrossAxisExtent,
                    childAspectRatio: metrics.childAspectRatio,
                    crossAxisSpacing: metrics.crossAxisSpacing,
                    mainAxisSpacing: metrics.mainAxisSpacing,
                  ),
                  itemCount: count,
                  itemBuilder: (_, idx) {
                    if (widget.isSeries) {
                      final s = state.visibleSeries[idx];
                      return VodPosterCard(
                        title: s.seriesName,
                        logoUrl: VodDetailLogic.titleLogoUrl(s.imdbId),
                        posterUrl: s.posterUrl,
                        backdropUrl: s.backdropUrl,
                        plot: s.plot,
                        genres: s.genres ??
                            (s.canonicalGenre != 'Otros'
                                ? s.canonicalGenre
                                : null),
                        year: s.year,
                        rating: s.rating,
                        metadataFetched: s.metadataFetched &&
                            !MediaMetadataService.needsSpanishLocalization(
                              plot: s.plot,
                              genres: s.genres,
                            ),
                        topCenterPill: s.seasonCount > 1
                            ? '${s.seasonCount} temp.'
                            : null,
                        subtitleExtra:
                            s.platform != 'Otros' ? s.platform : null,
                        isFavorite: s.isFavorite,
                        onTap: () => _openSeriesDetail(s),
                        onToggleFavorite: () => ctrl.toggleSeriesFavorite(s),
                        onNeedMetadata: () => ctrl.enrichSeriesIfNeeded(s),
                      );
                    } else {
                      final m = state.visibleMovies[idx];
                      final badge = ChannelNameNormalizer.extractBadgeFromName(
                        m.title,
                      );
                      return VodPosterCard(
                        title: m.cleanTitle,
                        logoUrl: VodDetailLogic.titleLogoUrl(m.imdbId),
                        posterUrl: m.posterUrl,
                        backdropUrl: m.backdropUrl,
                        plot: m.plot,
                        genres: m.genres ??
                            (m.canonicalGenre != 'Otros'
                                ? m.canonicalGenre
                                : null),
                        year: m.year,
                        rating: m.rating,
                        metadataFetched: m.metadataFetched &&
                            !MediaMetadataService.needsSpanishLocalization(
                              plot: m.plot,
                              genres: m.genres,
                            ),
                        topCenterPill: badge,
                        subtitleExtra:
                            m.platform != 'Otros' ? m.platform : null,
                        watchProgress: m.watchProgress,
                        isFavorite: m.isFavorite,
                        onTap: () => _openMovieDetail(m),
                        onToggleFavorite: () => ctrl.toggleVodFavorite(m),
                        onNeedMetadata: () => ctrl.enrichMovieIfNeeded(m),
                      );
                    }
                  },
                ),
        ),
      ],
    );
  }
}

/// Full-bleed auto-rotating Cinema Hero Banner with full D-Pad & mouse control.
class VodHeroBanner extends StatefulWidget {
  final bool isSeries;
  final FocusNode primaryCtaFocusNode;
  final VoidCallback? onFocusHeader;
  final VoidCallback? onMoveDown;
  final List<VodItem> heroMovies;
  final List<SeriesSummary> heroSeries;
  final void Function(VodItem) onOpenMovieDetail;
  final void Function(SeriesSummary) onOpenSeriesDetail;
  final void Function(VodItem) onPlayMovie;
  final void Function(VodItem) onToggleMovieFav;
  final void Function(SeriesSummary) onToggleSeriesFav;
  final void Function(VodItem) onEnrichMovie;
  final void Function(SeriesSummary) onEnrichSeries;
  final VoidCallback onOpenExplorerAll;
  final VoidCallback onOpenFavorites;
  final Duration? autoRotateInterval;
  final double topOverlayInset;

  const VodHeroBanner({
    super.key,
    required this.isSeries,
    required this.primaryCtaFocusNode,
    this.onFocusHeader,
    this.onMoveDown,
    required this.heroMovies,
    required this.heroSeries,
    required this.onOpenMovieDetail,
    required this.onOpenSeriesDetail,
    required this.onPlayMovie,
    required this.onToggleMovieFav,
    required this.onToggleSeriesFav,
    required this.onEnrichMovie,
    required this.onEnrichSeries,
    required this.onOpenExplorerAll,
    required this.onOpenFavorites,
    this.autoRotateInterval,
    this.topOverlayInset = 0.0,
  });

  @override
  State<VodHeroBanner> createState() => _VodHeroBannerState();
}

class _VodHeroBannerState extends State<VodHeroBanner> {
  final FocusNode _topFavFocusNode = FocusNode(debugLabel: 'VodHeroTopFav');
  final FocusNode _heroFavFocusNode = FocusNode(debugLabel: 'VodHeroFavBtn');
  int _index = 0;
  bool _hovered = false;
  Timer? _autoTimer;

  int get _count =>
      widget.isSeries ? widget.heroSeries.length : widget.heroMovies.length;

  Duration get _rotationPeriod =>
      widget.autoRotateInterval ??
      (PlatformCapabilities.isAndroid
          ? const Duration(seconds: 9)
          : const Duration(seconds: 8));

  @override
  void initState() {
    super.initState();
    _startAutoRotate();
    WidgetsBinding.instance.addPostFrameCallback((_) => _enrichCurrentHero());
  }

  @override
  void didUpdateWidget(covariant VodHeroBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isSeries != widget.isSeries || _index >= _count) {
      _index = 0;
      _startAutoRotate();
      WidgetsBinding.instance.addPostFrameCallback((_) => _enrichCurrentHero());
    } else if (oldWidget.autoRotateInterval != widget.autoRotateInterval) {
      _startAutoRotate();
    }
  }

  void _startAutoRotate() {
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(_rotationPeriod, (_) {
      if (!mounted || _hovered || _count <= 1) return;
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) return;
      setState(() => _index = (_index + 1) % _count);
      _enrichCurrentHero();
    });
  }

  void _goTo(int idx) {
    if (_count <= 0) return;
    final wrapped = ((idx % _count) + _count) % _count;
    setState(() => _index = wrapped);
    _startAutoRotate();
    _enrichCurrentHero();
  }

  void _step(int delta) {
    if (_count <= 1) return;
    _goTo(_index + delta);
  }

  void _enrichCurrentHero() {
    if (!mounted || _count == 0) return;
    final i = _index.clamp(0, _count - 1);
    if (widget.isSeries) {
      final s = widget.heroSeries[i];
      if (!s.metadataFetched ||
          s.castNames == null ||
          s.castNames!.isEmpty ||
          MediaMetadataService.needsSpanishLocalization(
            plot: s.plot,
            genres: s.genres,
          )) {
        widget.onEnrichSeries(s);
      }
    } else {
      final m = widget.heroMovies[i];
      if (!m.metadataFetched ||
          m.plot == null ||
          m.plot!.isEmpty ||
          m.castNames == null ||
          m.castNames!.isEmpty ||
          MediaMetadataService.needsSpanishLocalization(
            plot: m.plot,
            genres: m.genres,
          )) {
        widget.onEnrichMovie(m);
      }
    }
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _topFavFocusNode.dispose();
    _heroFavFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_count == 0) {
      return widget.topOverlayInset > 0
          ? SizedBox(height: widget.topOverlayInset)
          : const SizedBox.shrink();
    }
    final safeIdx = _index.clamp(0, _count - 1);
    final isAndroid = PlatformCapabilities.isAndroid;

    final VodItem? movie = widget.isSeries ? null : widget.heroMovies[safeIdx];
    final SeriesSummary? series =
        widget.isSeries ? widget.heroSeries[safeIdx] : null;

    final title = movie?.cleanTitle ?? series!.seriesName;
    final backdrop = (movie?.backdropUrl ?? series?.backdropUrl);
    final poster = (movie?.posterUrl ?? series?.posterUrl);
    final bgUrl = (backdrop != null && backdrop.startsWith('http'))
        ? backdrop
        : poster;
    final year = movie?.year ?? series?.year;
    final platform = movie?.platform ?? series!.platform;
    final genre = movie?.canonicalGenre ?? series!.canonicalGenre;
    final apiGenres = MediaMetadataService.localizeGenresToSpanish(
      movie?.genres ?? series?.genres,
    );
    final plot = movie?.plot ?? series?.plot;
    final rating = movie?.rating ?? series?.rating;
    final imdb = movie?.imdbRating ?? series?.imdbRating;
    final lb5 = movie?.letterboxdRating ?? series?.letterboxdRating;
    final tmdb = movie?.tmdbRating ?? series?.tmdbRating;
    final votes = movie?.voteCount ?? series?.voteCount ?? 0;
    final fetched = movie?.metadataFetched ?? series!.metadataFetched;
    final isFav = movie?.isFavorite ?? series!.isFavorite;

    final metaPieces = <String>[
      if (apiGenres != null && apiGenres.isNotEmpty)
        apiGenres.split(',').take(2).map((e) => e.trim()).join(', ')
      else if (genre != 'Otros')
        genre,
      if (year != null) '$year',
      if (platform != 'Otros') platform,
    ];

    final screenW = MediaQuery.sizeOf(context).width;
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final heroMemW = PlatformCapabilities.isAndroidTv
        ? (screenW * dpr).round().clamp(720, 1280)
        : (screenW * dpr).round().clamp(960, 1920);

    final heroBackdrop = Container(
      key: ValueKey('hero_bg_${widget.isSeries}_$safeIdx'),
      width: double.infinity,
      height: double.infinity,
      color: AppColors.canvas,
      child: (bgUrl != null && bgUrl.startsWith('http'))
          ? CachedNetworkImage(
              imageUrl: bgUrl,
              fit: BoxFit.cover,
              alignment: const Alignment(0.12, -0.42),
              memCacheWidth: heroMemW,
              filterQuality: FilterQuality.medium,
              fadeInDuration: isAndroid
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              fadeOutDuration: Duration.zero,
              errorWidget: (_, _, _) => const SizedBox.shrink(),
            )
          : null,
    );

    final viewportH = MediaQuery.sizeOf(context).height;
    final compactHeight = viewportH < 640;
    final extraOverlayHeight = widget.topOverlayInset > 0
        ? (widget.topOverlayInset * 0.65).roundToDouble()
        : 0.0;
    final heroHeight = (compactHeight
            ? 350.0
            : (viewportH * 0.54).clamp(420.0, 520.0))
        .roundToDouble() +
        extraOverlayHeight;
    final logoUrl = VodDetailLogic.titleLogoUrl(
      movie?.imdbId ?? series?.imdbId,
    );

    return RepaintBoundary(
      child: MouseRegion(
        onEnter: (_) => _hovered = true,
        onExit: (_) => _hovered = false,
        child: SizedBox(
          height: heroHeight,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Inset backdrop 2px above bottom so no 1px subpixel seam can bleed through.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                bottom: 2,
                child: isAndroid
                    ? heroBackdrop
                    : AnimatedSwitcher(
                        duration: const Duration(milliseconds: 460),
                        child: heroBackdrop,
                      ),
              ),

              // Restrained left-side scrim keeping text legible without hazing the artwork
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    stops: const [0.0, 0.25, 0.48, 0.70],
                    colors: [
                      AppColors.canvas.withValues(alpha: 0.76),
                      AppColors.canvas.withValues(alpha: 0.40),
                      AppColors.canvas.withValues(alpha: 0.10),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),

              // Crisp bottom cinema fade reaching solid AppColors.canvas cleanly at the edge
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.46, 0.76, 0.95, 1.0],
                    colors: [
                      AppColors.canvas.withValues(alpha: 0.06),
                      Colors.transparent,
                      AppColors.canvas.withValues(alpha: 0.56),
                      AppColors.canvas,
                      AppColors.canvas,
                    ],
                  ),
                ),
              ),

              // Main Editorial Content & Unified Focusable Action Row
              Positioned(
                left: isAndroid ? 22 : 28,
                bottom: 24,
                right: isAndroid ? 22 : 28,
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: (_, event) {
                    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                        widget.onMoveDown != null) {
                      widget.onMoveDown!();
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      if (_topFavFocusNode.canRequestFocus) {
                        _topFavFocusNode.requestFocus();
                        return KeyEventResult.handled;
                      }
                      if (widget.onFocusHeader != null) {
                        widget.onFocusHeader!();
                        return KeyEventResult.handled;
                      }
                    }
                    if (_count > 1 &&
                        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                      final primary = FocusManager.instance.primaryFocus;
                      if (primary == widget.primaryCtaFocusNode) {
                        _step(-1);
                        return KeyEventResult.handled;
                      }
                    }
                    if (_count > 1 &&
                        event.logicalKey == LogicalKeyboardKey.arrowRight) {
                      final primary = FocusManager.instance.primaryFocus;
                      if (primary == _heroFavFocusNode) {
                        _step(1);
                        return KeyEventResult.handled;
                      }
                    }
                    return KeyEventResult.ignored;
                  },
                  child: FocusTraversalGroup(
                    policy: OrderedTraversalPolicy(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 600),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              VodDetailTitleMark(
                                title: title,
                                logoUrl: logoUrl,
                                palette: VodDetailPalette.tv,
                                logoHeight: compactHeight ? 52 : 74,
                                titleSize: compactHeight ? 30 : 38,
                              ),
                              const SizedBox(height: 10),
                              if (metaPieces.isNotEmpty)
                                Text(
                                  metaPieces.join('  •  '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                    color: Colors.white.withValues(alpha: 0.88),
                                  ),
                                ),
                              const SizedBox(height: 8),
                              MultiSourceRatingBreakdown(
                                compositeRating: rating,
                                imdbRating: imdb,
                                letterboxdRating5: lb5,
                                tmdbRating: tmdb,
                                voteCount: votes,
                                loading: !fetched,
                                compact: true,
                              ),
                              if (plot != null && plot.trim().isNotEmpty) ...[
                                const SizedBox(height: 12),
                                Text(
                                  plot.trim(),
                                  maxLines: compactHeight ? 2 : 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.8,
                                    height: 1.46,
                                    color: Colors.white.withValues(alpha: 0.82),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),

                        // Unified focusable row: Netflix/Apple TV Pill CTAs + Carousel Dots
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: 10,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (movie != null) ...[
                                    _HeroActionButton(
                                      focusNode: widget.primaryCtaFocusNode,
                                      icon: Icons.play_arrow_rounded,
                                      label: movie.hasResume
                                          ? 'Continuar'
                                          : 'Reproducir',
                                      primary: true,
                                      onTap: () => widget.onPlayMovie(movie),
                                    ),
                                    _HeroIconControl(
                                      icon: Icons.info_outline_rounded,
                                      tooltip: 'Más información',
                                      onTap: () =>
                                          widget.onOpenMovieDetail(movie),
                                    ),
                                  ] else if (series != null) ...[
                                    _HeroActionButton(
                                      focusNode: widget.primaryCtaFocusNode,
                                      icon: Icons.play_arrow_rounded,
                                      label: 'Ver episodios',
                                      primary: true,
                                      onTap: () =>
                                          widget.onOpenSeriesDetail(series),
                                    ),
                                    _HeroIconControl(
                                      icon: Icons.info_outline_rounded,
                                      tooltip: 'Más información',
                                      onTap: () =>
                                          widget.onOpenSeriesDetail(series),
                                    ),
                                  ],
                                  _HeroIconControl(
                                    focusNode: _heroFavFocusNode,
                                    icon: isFav
                                        ? Icons.favorite_rounded
                                        : Icons.favorite_border_rounded,
                                    iconColor: isFav
                                        ? AppColors.onAirRed
                                        : AppColors.inkSecondary,
                                    tooltip: isFav
                                        ? 'Quitar de favoritos'
                                        : 'Añadir a favoritos',
                                    onTap: () {
                                      if (movie != null) {
                                        widget.onToggleMovieFav(movie);
                                      } else if (series != null) {
                                        widget.onToggleSeriesFav(series);
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ),

                            if (_count > 1) ...[
                              const SizedBox(width: 16),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${safeIdx + 1}/$_count',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                      color: AppColors.inkSecondary,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  ...List.generate(_count, (i) {
                                    final active = i == safeIdx;
                                    return GestureDetector(
                                      onTap: () => _goTo(i),
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.click,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 3,
                                            vertical: 6,
                                          ),
                                          child: Container(
                                            width: active ? 20 : 6,
                                            height: 4,
                                            decoration: BoxDecoration(
                                              color: active
                                                  ? AppColors.ink
                                                  : AppColors.ink.withValues(
                                                      alpha: 0.28,
                                                    ),
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Top-right quick actions inside Hero: Favoritos / Explorar catálogo
              Positioned(
                top: 14 + widget.topOverlayInset,
                right: isAndroid ? 22 : 28,
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: (_, event) {
                    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                        widget.onFocusHeader != null) {
                      widget.onFocusHeader!();
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                        widget.primaryCtaFocusNode.canRequestFocus) {
                      widget.primaryCtaFocusNode.requestFocus();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _HeroGhostAction(
                        focusNode: _topFavFocusNode,
                        icon: Icons.favorite_border_rounded,
                        label: 'Favoritos',
                        onTap: widget.onOpenFavorites,
                      ),
                      const SizedBox(width: 8),
                      _HeroGhostAction(
                        icon: Icons.tune_rounded,
                        label: 'Explorar catálogo',
                        onTap: widget.onOpenExplorerAll,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeroActionButton extends StatelessWidget {
  final FocusNode? focusNode;
  final IconData? icon;
  final String label;
  final bool primary;
  final VoidCallback onTap;

  const _HeroActionButton({
    this.focusNode,
    this.icon,
    required this.label,
    this.primary = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      focusNode: focusNode,
      onTap: onTap,
      ensureVisibleOnFocus: false,
      builder: (context, highlighted, focused) {
        final bg = primary
            ? (focused
                ? Colors.white
                : (highlighted
                    ? Colors.white.withValues(alpha: 0.90)
                    : Colors.white))
            : (focused
                ? Colors.white.withValues(alpha: 0.28)
                : (highlighted
                    ? Colors.white.withValues(alpha: 0.22)
                    : Colors.white.withValues(alpha: 0.14)));
        final fg = primary ? Colors.black : Colors.white;

        return AnimatedScale(
          scale: focused ? 1.04 : 1.0,
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 120),
          ),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 120),
            ),
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              color: focused
                  ? AppColors.canvas.withValues(alpha: 0.78)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: focused ? AppColors.focusRing : Colors.transparent,
                width: 2.2,
              ),
              boxShadow: focused
                  ? [
                      BoxShadow(
                        color: AppColors.focusRing.withValues(alpha: 0.40),
                        blurRadius: 14,
                        spreadRadius: 0.5,
                      ),
                    ]
                  : null,
            ),
            child: AnimatedContainer(
              duration: AppMotion.duration(
                context,
                const Duration(milliseconds: 120),
              ),
              padding: EdgeInsets.symmetric(
                horizontal: primary ? 26 : 22,
                vertical: 11.5,
              ),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: primary
                      ? Colors.transparent
                      : Colors.white.withValues(alpha: 0.16),
                  width: 1.0,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 20, color: fg),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HeroIconControl extends StatelessWidget {
  final FocusNode? focusNode;
  final IconData icon;
  final Color? iconColor;
  final String tooltip;
  final VoidCallback onTap;

  const _HeroIconControl({
    this.focusNode,
    required this.icon,
    this.iconColor,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: TvFocusable(
        focusNode: focusNode,
        onTap: onTap,
        ensureVisibleOnFocus: false,
        builder: (context, highlighted, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: focused
                ? Colors.white.withValues(alpha: 0.28)
                : (highlighted
                    ? Colors.white.withValues(alpha: 0.22)
                    : Colors.white.withValues(alpha: 0.14)),
            shape: BoxShape.circle,
            border: Border.all(
              color: focused
                  ? AppColors.focusRing
                  : Colors.white.withValues(alpha: 0.16),
              width: focused ? 2.0 : 1.0,
            ),
          ),
          child: Icon(
            icon,
            size: 20,
            color: focused
                ? AppColors.ink
                : (iconColor ?? AppColors.inkSecondary),
          ),
        ),
      ),
    );
  }
}

class _HeroGhostAction extends StatelessWidget {
  final FocusNode? focusNode;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _HeroGhostAction({
    this.focusNode,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      focusNode: focusNode,
      onTap: onTap,
      ensureVisibleOnFocus: false,
      builder: (context, highlighted, focused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: focused
              ? AppColors.surfaceLift
              : (highlighted
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.transparent),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: focused ? AppColors.focusRing : Colors.transparent,
            width: 1.6,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: (focused || highlighted)
                  ? AppColors.ink
                  : AppColors.ink.withValues(alpha: 0.85),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: (focused || highlighted)
                    ? AppColors.ink
                    : AppColors.ink.withValues(alpha: 0.88),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterDropdownControl<T> extends StatefulWidget {
  final IconData? leadingIcon;
  final String label;
  final bool active;
  final List<PopupMenuEntry<T>> items;
  final void Function(T) onSelected;

  const _FilterDropdownControl({
    this.leadingIcon,
    required this.label,
    required this.active,
    required this.items,
    required this.onSelected,
  });

  @override
  State<_FilterDropdownControl<T>> createState() =>
      _FilterDropdownControlState<T>();
}

class _FilterDropdownControlState<T> extends State<_FilterDropdownControl<T>> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      onFocusChange: (f) {
        if (_focused != f) setState(() => _focused = f);
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: PopupMenuButton<T>(
          onSelected: widget.onSelected,
          itemBuilder: (_) => widget.items,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: _focused
                  ? AppColors.surfaceLift
                  : (widget.active
                      ? AppColors.signalAmber.withValues(alpha: 0.14)
                      : (_hovered
                          ? AppColors.ink.withValues(alpha: 0.06)
                          : Colors.transparent)),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: _focused ? AppColors.focusRing : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.leadingIcon != null) ...[
                  Icon(
                    widget.leadingIcon,
                    size: 14,
                    color: widget.active
                        ? AppColors.signalAmber
                        : AppColors.inkMuted,
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight:
                        widget.active ? FontWeight.w600 : FontWeight.w500,
                    color: _focused
                        ? AppColors.ink
                        : (widget.active
                            ? AppColors.signalAmber
                            : (_hovered
                                ? AppColors.ink
                                : AppColors.inkSecondary)),
                  ),
                ),
                const SizedBox(width: 3),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 15,
                  color: widget.active
                      ? AppColors.signalAmber
                      : AppColors.inkMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HydratingVodState extends StatelessWidget {
  const _HydratingVodState();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppColors.ink,
            ),
          ),
          SizedBox(height: 16),
          Text(
            'Cargando catálogo',
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          SizedBox(height: 6),
          Text(
            'Organizando plataformas, géneros y puntuaciones.',
            style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
          ),
        ],
      ),
    );
  }
}

class _EmptyVodState extends StatelessWidget {
  final bool isSeries;
  final VoidCallback onOpenPlaylists;

  const _EmptyVodState({
    required this.isSeries,
    required this.onOpenPlaylists,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isSeries
                    ? 'No hay series en esta lista'
                    : 'No hay películas en esta lista',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Añade una lista M3U con catálogo VOD o credenciales Xtream para ver aquí tus películas y series.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: AppColors.inkSecondary,
                ),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: onOpenPlaylists,
                child: const Text('Gestionar listas'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
