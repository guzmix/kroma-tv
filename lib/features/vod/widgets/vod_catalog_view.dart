import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/channel_name_normalizer.dart';
import '../../../core/utils/platform_capabilities.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/vod_item.dart';
import '../../../data/services/vod_taxonomy.dart';
import '../../../player/iptv_player_controller.dart';
import 'vod_detail_dialogs.dart';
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
        maxCrossAxisExtent: 126,
        childAspectRatio: 0.58,
        crossAxisSpacing: 12,
        mainAxisSpacing: 18,
        horizontalPadding: 22,
        shelfCardWidth: 118,
        shelfHeight: 222,
        verticalCacheExtent: isAndroid ? 260 : 560,
        gridCacheExtent: isAndroid ? 280 : 600,
      );
    }
    return const VodLayoutMetrics(
      maxCrossAxisExtent: 140,
      childAspectRatio: 0.58,
      crossAxisSpacing: 14,
      mainAxisSpacing: 20,
      horizontalPadding: 26,
      shelfCardWidth: 132,
      shelfHeight: 246,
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

class VodCatalogView extends ConsumerStatefulWidget {
  final bool isSeries;
  final VoidCallback onOpenPlaylists;

  const VodCatalogView({
    super.key,
    required this.isSeries,
    required this.onOpenPlaylists,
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

  NuvioShelfFocusHandle _handleFor(String key) =>
      _shelfHandles.putIfAbsent(key, NuvioShelfFocusHandle.new);

  @override
  void didUpdateWidget(covariant VodCatalogView oldWidget) {
    super.didUpdateWidget(oldWidget);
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
    }
  }

  void _openMovieDetail(VodItem movie) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.78),
      builder: (_) => MovieDetailDialog(movie: movie),
    );
  }

  void _openSeriesDetail(SeriesSummary series) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.78),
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
    final state = ref.watch(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);

    final totalInDb =
        widget.isSeries ? state.seriesTotalCount : state.moviesTotalCount;

    if (totalInDb == 0) {
      return Container(
        color: AppColors.canvas,
        child: state.isHydratingVod
            ? const _HydratingVodState()
            : _EmptyVodState(
                isSeries: widget.isSeries,
                onOpenPlaylists: widget.onOpenPlaylists,
              ),
      );
    }

    final explorerOpen =
        widget.isSeries ? state.seriesExplorerOpen : state.movieExplorerOpen;

    return Container(
      color: AppColors.canvas,
      child: explorerOpen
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
    final genreRowKeys = widget.isSeries
        ? home.seriesGenreRows.keys.toList()
        : home.movieGenreRows.keys.toList();

    // Deterministic vertical shelf order so every ↓ / ↑ lands on index 0 (leftmost item)
    final shelfOrder = <String>[
      if (home.continueWatching.isNotEmpty) 'continue',
      if ((widget.isSeries ? home.topSeries.length : home.topMovies.length) > 0)
        'top25',
      if (platforms.isNotEmpty) 'platforms',
      if (home.genreCards.isNotEmpty) 'genres',
      if (activeDecades.isNotEmpty) 'decades',
      if (home.directorCards.isNotEmpty) 'directors',
      if (home.actorCards.isNotEmpty) 'actors',
      for (final g in genreRowKeys) 'genre_$g',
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
            primaryCtaFocusNode: _heroPrimaryFocusNode,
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
              height: 164,
              itemScrollStep: 600,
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
                );
              },
            ),
          ),

        // 3. Daily Rotating Top 25
        SliverToBoxAdapter(
          child: widget.isSeries
              ? NuvioHorizontalShelf(
                  title: 'Top 25 series del día',
                  height: metrics.shelfHeight,
                  itemScrollStep: metrics.shelfCardWidth * 3.5,
                  focusHandle: _handleFor('top25'),
                  onMoveUp: moveUpFor('top25'),
                  onMoveDown: moveDownFor('top25'),
                  onSeeAll: () => ctrl.openSeriesExplorer(
                    sortMode: VodSortMode.acclaimed,
                  ),
                  itemCount: home.topSeries.length,
                  itemBuilder: (_, idx) {
                    final s = home.topSeries[idx];
                    return SizedBox(
                      width: metrics.shelfCardWidth,
                      child: VodPosterCard(
                        title: s.seriesName,
                        posterUrl: s.posterUrl,
                        year: s.year,
                        rating: s.rating,
                        metadataFetched: s.metadataFetched &&
                            (s.castNames != null && s.castNames!.isNotEmpty),
                        rankNumber: idx + 1,
                        subtitleExtra:
                            s.platform != 'Otros' ? s.platform : null,
                        isFavorite: s.isFavorite,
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
                  title: 'Top 25 películas del día',
                  height: metrics.shelfHeight,
                  itemScrollStep: metrics.shelfCardWidth * 3.5,
                  focusHandle: _handleFor('top25'),
                  onMoveUp: moveUpFor('top25'),
                  onMoveDown: moveDownFor('top25'),
                  onSeeAll: () => ctrl.openMovieExplorer(
                    sortMode: VodSortMode.acclaimed,
                  ),
                  itemCount: home.topMovies.length,
                  itemBuilder: (_, idx) {
                    final m = home.topMovies[idx];
                    return SizedBox(
                      width: metrics.shelfCardWidth,
                      child: VodPosterCard(
                        title: m.cleanTitle,
                        posterUrl: m.posterUrl,
                        year: m.year,
                        rating: m.rating,
                        metadataFetched: m.metadataFetched &&
                            (m.castNames != null && m.castNames!.isNotEmpty),
                        rankNumber: idx + 1,
                        subtitleExtra:
                            m.platform != 'Otros' ? m.platform : null,
                        watchProgress: m.watchProgress,
                        isFavorite: m.isFavorite,
                        onTap: () => _openMovieDetail(m),
                        onToggleFavorite: () => ctrl.toggleVodFavorite(m),
                        onNeedMetadata: () => ctrl.enrichMovieIfNeeded(m),
                      ),
                    );
                  },
                ),
        ),

        // 4. Streaming Platforms
        if (platforms.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Plataformas',
              height: 108,
              itemScrollStep: 520,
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

        // 5. Unified Genres
        if (home.genreCards.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Géneros',
              height: 118,
              itemScrollStep: 520,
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

        // 6. Decades
        if (activeDecades.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Décadas',
              height: 108,
              itemScrollStep: 480,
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

        // 6b. Directors shelf (populated automatically from catalog metadata)
        if (home.directorCards.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Directores',
              height: 108,
              itemScrollStep: 480,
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

        // 6c. Actors / Cast shelf (populated automatically from catalog metadata)
        if (home.actorCards.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Actores',
              height: 108,
              itemScrollStep: 480,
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

        // 7. Curated Unified Genre Poster Rows
        if (!widget.isSeries)
          ...home.movieGenreRows.entries.map(
            (entry) => SliverToBoxAdapter(
              child: NuvioHorizontalShelf(
                title: entry.key,
                height: metrics.shelfHeight,
                itemScrollStep: metrics.shelfCardWidth * 3.5,
                focusHandle: _handleFor('genre_${entry.key}'),
                onMoveUp: moveUpFor('genre_${entry.key}'),
                onMoveDown: moveDownFor('genre_${entry.key}'),
                onSeeAll: () => ctrl.openMovieExplorer(genre: entry.key),
                itemCount: entry.value.length,
                itemBuilder: (_, idx) {
                  final m = entry.value[idx];
                  final qBadge = ChannelNameNormalizer.extractBadgeFromName(
                    m.title,
                  );
                  return SizedBox(
                    width: metrics.shelfCardWidth,
                    child: VodPosterCard(
                      title: m.cleanTitle,
                      posterUrl: m.posterUrl,
                      year: m.year,
                      rating: m.rating,
                      metadataFetched: m.metadataFetched,
                      topCenterPill: qBadge,
                      subtitleExtra: m.platform != 'Otros' ? m.platform : null,
                      watchProgress: m.watchProgress,
                      isFavorite: m.isFavorite,
                      onTap: () => _openMovieDetail(m),
                      onToggleFavorite: () => ctrl.toggleVodFavorite(m),
                      onNeedMetadata: () => ctrl.enrichMovieIfNeeded(m),
                    ),
                  );
                },
              ),
            ),
          )
        else
          ...home.seriesGenreRows.entries.map(
            (entry) => SliverToBoxAdapter(
              child: NuvioHorizontalShelf(
                title: entry.key,
                height: metrics.shelfHeight,
                itemScrollStep: metrics.shelfCardWidth * 3.5,
                focusHandle: _handleFor('genre_${entry.key}'),
                onMoveUp: moveUpFor('genre_${entry.key}'),
                onMoveDown: moveDownFor('genre_${entry.key}'),
                onSeeAll: () => ctrl.openSeriesExplorer(genre: entry.key),
                itemCount: entry.value.length,
                itemBuilder: (_, idx) {
                  final s = entry.value[idx];
                  return SizedBox(
                    width: metrics.shelfCardWidth,
                    child: VodPosterCard(
                      title: s.seriesName,
                      posterUrl: s.posterUrl,
                      year: s.year,
                      rating: s.rating,
                      metadataFetched: s.metadataFetched,
                      topCenterPill: s.seasonCount > 1
                          ? '${s.seasonCount} temp.'
                          : null,
                      subtitleExtra: s.platform != 'Otros' ? s.platform : null,
                      isFavorite: s.isFavorite,
                      onTap: () => _openSeriesDetail(s),
                      onToggleFavorite: () => ctrl.toggleSeriesFavorite(s),
                      onNeedMetadata: () => ctrl.enrichSeriesIfNeeded(s),
                    ),
                  );
                },
              ),
            ),
          ),

        const SliverToBoxAdapter(child: SizedBox(height: 44)),
      ],
    );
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
              Row(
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
                        posterUrl: s.posterUrl,
                        year: s.year,
                        rating: s.rating,
                        metadataFetched: s.metadataFetched,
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
                        posterUrl: m.posterUrl,
                        year: m.year,
                        rating: m.rating,
                        metadataFetched: m.metadataFetched,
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

  const VodHeroBanner({
    super.key,
    required this.isSeries,
    required this.primaryCtaFocusNode,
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
  });

  @override
  State<VodHeroBanner> createState() => _VodHeroBannerState();
}

class _VodHeroBannerState extends State<VodHeroBanner> {
  final FocusNode _topFavFocusNode = FocusNode(debugLabel: 'VodHeroTopFav');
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
      if (!s.metadataFetched || s.castNames == null || s.castNames!.isEmpty) {
        widget.onEnrichSeries(s);
      }
    } else {
      final m = widget.heroMovies[i];
      if (!m.metadataFetched ||
          m.plot == null ||
          m.plot!.isEmpty ||
          m.castNames == null ||
          m.castNames!.isEmpty) {
        widget.onEnrichMovie(m);
      }
    }
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _topFavFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_count == 0) return const SizedBox.shrink();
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
    final apiGenres = movie?.genres ?? series?.genres;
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
    ];

    final heroBackdrop = Container(
      key: ValueKey('hero_bg_${widget.isSeries}_$safeIdx'),
      width: double.infinity,
      height: double.infinity,
      color: AppColors.canvas,
      child: (bgUrl != null && bgUrl.startsWith('http'))
          ? CachedNetworkImage(
              imageUrl: bgUrl,
              fit: BoxFit.cover,
              alignment: const Alignment(0.25, -0.22),
              memCacheWidth: isAndroid ? 720 : 1280,
              filterQuality:
                  isAndroid ? FilterQuality.low : FilterQuality.medium,
              fadeInDuration: isAndroid
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              fadeOutDuration: Duration.zero,
              errorWidget: (_, _, _) => const SizedBox.shrink(),
            )
          : null,
    );

    final compactHeight = MediaQuery.sizeOf(context).height < 640;

    return RepaintBoundary(
      child: MouseRegion(
        onEnter: (_) => _hovered = true,
        onExit: (_) => _hovered = false,
        child: SizedBox(
          height: compactHeight ? 308 : 412,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Cinema backdrop (lightweight instant swap on Android TV, smooth fade on desktop)
              if (isAndroid)
                heroBackdrop
              else
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 460),
                  child: heroBackdrop,
                ),

              // Left-to-right matte theater scrim
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    stops: [0.0, 0.38, 0.72, 1.0],
                    colors: [
                      Color(0xFA0E0F12),
                      Color(0xDF0E0F12),
                      Color(0x520E0F12),
                      Color(0x180E0F12),
                    ],
                  ),
                ),
              ),

              // Bottom seamless melt into canvas
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.0, 0.52, 0.85, 1.0],
                    colors: [
                      Color(0x560E0F12),
                      Colors.transparent,
                      Color(0xCC0E0F12),
                      Color(0xFF0E0F12),
                    ],
                  ),
                ),
              ),

              // Main Editorial Content & Unified Focusable Action Row
              // (placed FIRST in widget tree so ↓ from TopHeaderBar always lands on "Ver detalles")
              Positioned(
                left: 34,
                bottom: 26,
                right: 34,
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
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                        _topFavFocusNode.canRequestFocus) {
                      _topFavFocusNode.requestFocus();
                      return KeyEventResult.handled;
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
                              Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: AppFonts.display,
                                  fontSize: compactHeight ? 36 : 44,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.2,
                                  height: 1.02,
                                  color: AppColors.ink,
                                  shadows: isAndroid
                                      ? null
                                      : const [
                                          Shadow(
                                            color: Colors.black87,
                                            blurRadius: 20,
                                          ),
                                        ],
                                ),
                              ),
                              const SizedBox(height: 8),
                              if (metaPieces.isNotEmpty || platform != 'Otros')
                                Wrap(
                                  spacing: 16,
                                  runSpacing: 4,
                                  crossAxisAlignment:
                                      WrapCrossAlignment.center,
                                  children: [
                                    ...metaPieces.map(
                                      (piece) => Text(
                                        piece,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                          color: AppColors.inkSecondary,
                                        ),
                                      ),
                                    ),
                                    if (platform != 'Otros')
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(
                                            alpha: 0.30,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            AppRadii.small,
                                          ),
                                          border: Border.all(
                                            color: AppColors.hairlineStrong,
                                          ),
                                        ),
                                        child: Text(
                                          platform,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w500,
                                            color: AppColors.inkSecondary,
                                          ),
                                        ),
                                      ),
                                  ],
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
                                const SizedBox(height: 10),
                                Text(
                                  plot.trim(),
                                  maxLines: compactHeight ? 2 : 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    height: 1.44,
                                    color: Color(0xFFB5B9C4),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Unified focusable row: Primary CTAs + Favorite + Carousel Prev/Dots/Next
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: 10,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  _HeroActionButton(
                                    focusNode: widget.primaryCtaFocusNode,
                                    label: 'Ver detalles',
                                    primary: true,
                                    onTap: () {
                                      if (movie != null) {
                                        widget.onOpenMovieDetail(movie);
                                      } else if (series != null) {
                                        widget.onOpenSeriesDetail(series);
                                      }
                                    },
                                  ),
                                  if (movie != null)
                                    _HeroActionButton(
                                      icon: Icons.play_arrow_rounded,
                                      label: movie.hasResume
                                          ? 'Continuar'
                                          : 'Reproducir',
                                      onTap: () => widget.onPlayMovie(movie),
                                    ),
                                  _HeroIconControl(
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
                                  if (_count > 1) ...[
                                    const SizedBox(width: 4),
                                    _HeroIconControl(
                                      icon: Icons.chevron_left_rounded,
                                      tooltip: 'Banner anterior',
                                      onTap: () => _step(-1),
                                    ),
                                    _HeroIconControl(
                                      icon: Icons.chevron_right_rounded,
                                      tooltip: 'Siguiente banner',
                                      onTap: () => _step(1),
                                    ),
                                  ],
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

              // Top bar inside Hero: "Destacadas de hoy" + Favoritos / Explorar catálogo
              Positioned(
                top: 14,
                left: 34,
                right: 28,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.isSeries
                            ? 'Series destacadas de hoy'
                            : 'Películas destacadas de hoy',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.2,
                          color: AppColors.ink.withValues(alpha: 0.62),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onKeyEvent: (_, event) {
                        if ((event is KeyDownEvent ||
                                event is KeyRepeatEvent) &&
                            event.logicalKey == LogicalKeyboardKey.arrowDown &&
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
                  ],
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
                    ? AppColors.ink.withValues(alpha: 0.92)
                    : AppColors.ink))
            : (focused
                ? AppColors.surfaceLift
                : (highlighted
                    ? AppColors.ink.withValues(alpha: 0.18)
                    : AppColors.ink.withValues(alpha: 0.10)));
        final fg = primary ? AppColors.canvas : AppColors.ink;

        final button = Container(
          padding: EdgeInsets.symmetric(
            horizontal: primary ? 20 : 16,
            vertical: 10,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppRadii.medium),
            border: Border.all(
              color: focused
                  ? (primary ? AppColors.signalAmber : AppColors.focusRing)
                  : (primary
                      ? Colors.transparent
                      : AppColors.ink.withValues(alpha: 0.22)),
              width: focused ? 2.2 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: fg),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        );
        if (primary) return button;
        return ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.medium),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
            child: button,
          ),
        );
      },
    );
  }
}

class _HeroIconControl extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String tooltip;
  final VoidCallback onTap;

  const _HeroIconControl({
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
        onTap: onTap,
        ensureVisibleOnFocus: false,
        builder: (context, highlighted, focused) => ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.medium),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
            child: Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: focused
                    ? AppColors.surfaceLift
                    : (highlighted
                        ? AppColors.ink.withValues(alpha: 0.18)
                        : AppColors.ink.withValues(alpha: 0.09)),
                borderRadius: BorderRadius.circular(AppRadii.medium),
                border: Border.all(
                  color: focused
                      ? AppColors.focusRing
                      : AppColors.ink.withValues(alpha: 0.16),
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
      builder: (context, highlighted, focused) => ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.small),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(
              color: focused
                  ? AppColors.surfaceLift
                  : (highlighted
                      ? AppColors.canvas.withValues(alpha: 0.65)
                      : Colors.black.withValues(alpha: 0.28)),
              borderRadius: BorderRadius.circular(AppRadii.small),
              border: Border.all(
                color: focused
                    ? AppColors.focusRing
                    : AppColors.hairlineStrong,
                width: focused ? 1.8 : 1,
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
