import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/channel_name_normalizer.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/vod_item.dart';
import '../../../data/services/vod_taxonomy.dart';
import '../../../player/iptv_player_controller.dart';
import 'vod_detail_dialogs.dart';
import 'vod_nuvio_shelves.dart';
import 'vod_poster_card.dart';

/// Nuvio / Netflix / HBO-style Movies & Series Experience:
/// - Mode 1 (Default): Full-bleed Hero Banner + Continue Watching + Top 25 (Bayesian multi-source
///   IMDb + Letterboxd + TMDB) + Branded Platforms + Unified Genres + Decades + Genre Carousels.
/// - Mode 2 (Explorer): Cross-platform unified grid with combinable filters
///   (Platform × Genre × Decade × Favorites × Search × Sort).
const String _kAllFilterSentinel = '__ALL__';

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
  Timer? _searchDebounce;

  @override
  void didUpdateWidget(covariant VodCatalogView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isSeries != widget.isSeries) {
      final s = ref.read(kromaControllerProvider);
      _explorerSearchCtrl.text =
          widget.isSeries ? s.seriesSearchQuery : s.movieSearchQuery;
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _explorerSearchCtrl.dispose();
    super.dispose();
  }

  void _openMovieDetail(VodItem movie) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.8),
      builder: (_) => MovieDetailDialog(movie: movie),
    );
  }

  void _openSeriesDetail(SeriesSummary series) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.8),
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
        color: const Color(0xFF090C11),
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
      color: const Color(0xFF090C11),
      child: explorerOpen
          ? _buildUnifiedExplorer(state, ctrl)
          : _buildCinematicHome(state, ctrl),
    );
  }

  // =========================================================================
  // MODE 1: NUVIO / NETFLIX CINEMATIC HOME
  // =========================================================================

  Widget _buildCinematicHome(KromaAppState state, KromaController ctrl) {
    final home = widget.isSeries ? state.seriesHomeData : state.movieHomeData;
    final platforms = orderedPlatformEntries(home.platformCounts);

    return CustomScrollView(
      key: PageStorageKey('vod_home_${widget.isSeries ? "series" : "movies"}'),
      scrollCacheExtent: const ScrollCacheExtent.pixels(900),
      slivers: [
        // 1. Full-Bleed Auto-Rotating Cinema Hero Banner
        SliverToBoxAdapter(
          child: _VodHeroBanner(
            isSeries: widget.isSeries,
            heroMovies: home.heroMovies,
            heroSeries: home.heroSeries,
            onOpenMovieDetail: _openMovieDetail,
            onOpenSeriesDetail: _openSeriesDetail,
            onPlayMovie: (m) => ctrl.playVod(m),
            onToggleMovieFav: (m) => ctrl.toggleVodFavorite(m),
            onToggleSeriesFav: (s) => ctrl.toggleSeriesFavorite(s),
            onEnrichMovie: (m) =>
                ctrl.enrichMovieIfNeeded(m, fetchDetailPlot: true),
            onEnrichSeries: (s) => ctrl.enrichSeriesIfNeeded(s),
            onOpenExplorerAll: () => widget.isSeries
                ? ctrl.openSeriesExplorer()
                : ctrl.openMovieExplorer(),
            onOpenFavorites: () => widget.isSeries
                ? ctrl.openSeriesExplorer(onlyFavorites: true)
                : ctrl.openMovieExplorer(onlyFavorites: true),
          ),
        ),

        // 2. Continue Watching (16:9 backdrop cards with progress bar)
        if (home.continueWatching.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Continuar viendo',
              height: 168,
              itemScrollStep: 600,
              itemCount: home.continueWatching.length,
              itemBuilder: (_, idx) {
                final item = home.continueWatching[idx];
                return ContinueWatchingCard(
                  item: item,
                  onTap: () => ctrl.playVod(item),
                );
              },
            ),
          ),

        // 3. Top 25 Ranked (Acclaimed Classics + Multi-Source Average)
        SliverToBoxAdapter(
          child: widget.isSeries
              ? NuvioHorizontalShelf(
                  title: 'Top 25 Series',
                  badgeText: 'IMDb · TMDB',
                  height: 292,
                  onSeeAll: () => ctrl.openSeriesExplorer(
                    sortMode: VodSortMode.acclaimed,
                  ),
                  itemCount: home.topSeries.length,
                  itemBuilder: (_, idx) {
                    final s = home.topSeries[idx];
                    return SizedBox(
                      width: 158,
                      child: VodPosterCard(
                        title: s.seriesName,
                        posterUrl: s.posterUrl,
                        year: s.year,
                        rating: s.rating,
                        metadataFetched: s.metadataFetched,
                        rankNumber: idx + 1,
                        subtitleExtra:
                            s.platform != 'Otros' ? s.platform : null,
                        isFavorite: s.isFavorite,
                        onTap: () => _openSeriesDetail(s),
                        onToggleFavorite: () => ctrl.toggleSeriesFavorite(s),
                        onNeedMetadata: () => ctrl.enrichSeriesIfNeeded(s),
                      ),
                    );
                  },
                )
              : NuvioHorizontalShelf(
                  title: 'Top 25 Películas',
                  badgeText: 'Media IMDb · Letterboxd · TMDB',
                  height: 292,
                  onSeeAll: () => ctrl.openMovieExplorer(
                    sortMode: VodSortMode.acclaimed,
                  ),
                  itemCount: home.topMovies.length,
                  itemBuilder: (_, idx) {
                    final m = home.topMovies[idx];
                    return SizedBox(
                      width: 158,
                      child: VodPosterCard(
                        title: m.cleanTitle,
                        posterUrl: m.posterUrl,
                        year: m.year,
                        rating: m.rating,
                        metadataFetched: m.metadataFetched,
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

        // 4. Streaming Platforms (Netflix, Prime Video, Disney+, HBO Max, Apple TV+, Hulu)
        if (platforms.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Plataformas',
              badgeText: 'Categorías unificadas',
              height: 118,
              itemScrollStep: 520,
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

        // 5. Unified Genres (merges Netflix + HBO + Disney + Prime + Apple + Hulu)
        if (home.genreCards.isNotEmpty)
          SliverToBoxAdapter(
            child: NuvioHorizontalShelf(
              title: 'Géneros',
              badgeText: 'Todas las plataformas',
              height: 126,
              itemScrollStep: 520,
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

        // 6. Decades (20s, 10s, 00s, 90s, 80s, < 80s)
        if (home.decadeCounts.isNotEmpty)
          SliverToBoxAdapter(
            child: Builder(
              builder: (_) {
                final activeDecades = VodTaxonomy.decades
                    .where((d) => (home.decadeCounts[d.$1] ?? 0) > 0)
                    .toList();
                return NuvioHorizontalShelf(
                  title: 'Décadas',
                  height: 116,
                  itemScrollStep: 480,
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
                height: 288,
                onSeeAll: () => ctrl.openMovieExplorer(genre: entry.key),
                itemCount: entry.value.length,
                itemBuilder: (_, idx) {
                  final m = entry.value[idx];
                  final qBadge = ChannelNameNormalizer.extractBadgeFromName(
                    m.title,
                  );
                  return SizedBox(
                    width: 156,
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
                height: 288,
                onSeeAll: () => ctrl.openSeriesExplorer(genre: entry.key),
                itemCount: entry.value.length,
                itemBuilder: (_, idx) {
                  final s = entry.value[idx];
                  return SizedBox(
                    width: 156,
                    child: VodPosterCard(
                      title: s.seriesName,
                      posterUrl: s.posterUrl,
                      year: s.year,
                      rating: s.rating,
                      metadataFetched: s.metadataFetched,
                      topCenterPill: s.seasonCount > 1
                          ? '${s.seasonCount} Temp'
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
  // MODE 2: UNIFIED CROSS-PLATFORM FILTERABLE EXPLORER
  // =========================================================================

  Widget _buildUnifiedExplorer(KromaAppState state, KromaController ctrl) {
    final home = widget.isSeries ? state.seriesHomeData : state.movieHomeData;
    final selectedPlatform =
        widget.isSeries ? state.seriesPlatformFilter : state.moviePlatformFilter;
    final selectedGenre =
        widget.isSeries ? state.seriesGenreFilter : state.movieGenreFilter;
    final selectedDecade =
        widget.isSeries ? state.seriesDecadeFilter : state.movieDecadeFilter;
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

    final hasAnyFilter = selectedPlatform != null ||
        selectedGenre != null ||
        selectedDecade != null ||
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
      if (onlyFav) 'Favoritos',
    ];

    return Column(
      children: [
        // Explorer Header + Combinable Filter Controls
        Container(
          padding: const EdgeInsets.fromLTRB(26, 14, 26, 14),
          decoration: BoxDecoration(
            color: const Color(0xFF0E131B),
            border: Border(
              bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () => widget.isSeries
                        ? ctrl.closeSeriesExplorer()
                        : ctrl.closeMovieExplorer(),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.2),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                    ),
                    icon: const Icon(Icons.arrow_back_rounded, size: 17),
                    label: const Text(
                      'Inicio',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            titleParts.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '$count resultados',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.accentCyan,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 268,
                    child: TvTextField(
                      controller: _explorerSearchCtrl,
                      labelText: widget.isSeries
                          ? 'Buscar series'
                          : 'Buscar películas',
                      hintText: 'Escribe título...',
                      onChanged: _onSearchChanged,
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        size: 17,
                        color: AppColors.textMuted,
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

              // Combinable Filter Pills: Platform × Genre × Decade × Favorites × Sort
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _FilterDropdownPill<String>(
                    icon: Icons.live_tv_rounded,
                    label: selectedPlatform ?? 'Todas las plataformas',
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

                  _FilterDropdownPill<String>(
                    icon: Icons.category_outlined,
                    label: selectedGenre ?? 'Todos los géneros',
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

                  _FilterDropdownPill<String>(
                    icon: Icons.calendar_today_rounded,
                    label: selectedDecade != null
                        ? (VodTaxonomy.decades
                                .where((d) => d.$1 == selectedDecade)
                                .firstOrNull
                                ?.$2 ??
                            selectedDecade)
                        : 'Todas las décadas',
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

                  // Favorites Toggle Pill
                  InkWell(
                    borderRadius: BorderRadius.circular(20),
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
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 7.5,
                      ),
                      decoration: BoxDecoration(
                        color: onlyFav
                            ? AppColors.accentLive.withValues(alpha: 0.2)
                            : Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: onlyFav
                              ? AppColors.accentLive
                              : Colors.white.withValues(alpha: 0.14),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            onlyFav
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 15,
                            color: onlyFav
                                ? AppColors.accentLive
                                : const Color(0xFFC5D0DE),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Favoritos',
                            style: TextStyle(
                              fontSize: 12.2,
                              fontWeight: FontWeight.w700,
                              color: onlyFav
                                  ? Colors.white
                                  : const Color(0xFFC5D0DE),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Sort Dropdown Pill
                  _FilterDropdownPill<VodSortMode>(
                    icon: Icons.sort_rounded,
                    label: sortMode.label,
                    active: false,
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
                    TextButton.icon(
                      onPressed: () {
                        _explorerSearchCtrl.clear();
                        if (widget.isSeries) {
                          ctrl.openSeriesExplorer();
                        } else {
                          ctrl.openMovieExplorer();
                        }
                      },
                      icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
                      label: const Text('Limpiar filtros'),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.accentCyan,
                      ),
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
                      const Icon(
                        Icons.movie_filter_outlined,
                        size: 46,
                        color: AppColors.textMuted,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'No hay títulos que coincidan con estos filtros',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: () {
                          _explorerSearchCtrl.clear();
                          if (widget.isSeries) {
                            ctrl.openSeriesExplorer();
                          } else {
                            ctrl.openMovieExplorer();
                          }
                        },
                        child: const Text('Restablecer filtros'),
                      ),
                    ],
                  ),
                )
              : GridView.builder(
                  scrollCacheExtent: const ScrollCacheExtent.pixels(800),
                  padding: const EdgeInsets.fromLTRB(26, 20, 26, 36),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 186,
                    childAspectRatio: 0.58,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 20,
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
                            ? '${s.seasonCount} Temp'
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

/// Full-bleed auto-rotating Nuvio Hero Banner at the top of Movies / Series Home.
class _VodHeroBanner extends StatefulWidget {
  final bool isSeries;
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

  const _VodHeroBanner({
    required this.isSeries,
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
  });

  @override
  State<_VodHeroBanner> createState() => _VodHeroBannerState();
}

class _VodHeroBannerState extends State<_VodHeroBanner> {
  int _index = 0;
  bool _hovered = false;
  Timer? _autoTimer;

  int get _count =>
      widget.isSeries ? widget.heroSeries.length : widget.heroMovies.length;

  @override
  void initState() {
    super.initState();
    _startAutoRotate();
    WidgetsBinding.instance.addPostFrameCallback((_) => _enrichCurrentHero());
  }

  @override
  void didUpdateWidget(covariant _VodHeroBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isSeries != widget.isSeries || _index >= _count) {
      _index = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) => _enrichCurrentHero());
    }
  }

  void _startAutoRotate() {
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!mounted || _hovered || _count <= 1) return;
      setState(() => _index = (_index + 1) % _count);
      _enrichCurrentHero();
    });
  }

  void _goTo(int idx) {
    if (idx < 0 || idx >= _count) return;
    setState(() => _index = idx);
    _enrichCurrentHero();
  }

  void _enrichCurrentHero() {
    if (!mounted || _count == 0) return;
    final i = _index.clamp(0, _count - 1);
    if (widget.isSeries) {
      final s = widget.heroSeries[i];
      if (!s.metadataFetched) widget.onEnrichSeries(s);
    } else {
      final m = widget.heroMovies[i];
      if (!m.metadataFetched || m.plot == null || m.plot!.isEmpty) {
        widget.onEnrichMovie(m);
      }
    }
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_count == 0) return const SizedBox.shrink();
    final safeIdx = _index.clamp(0, _count - 1);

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
        apiGenres.split(',').take(3).map((e) => e.trim()).join(' · ')
      else if (genre != 'Otros')
        genre,
      if (year != null) '$year',
      if (platform != 'Otros') platform,
    ];

    return MouseRegion(
      onEnter: (_) => _hovered = true,
      onExit: (_) => _hovered = false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height < 640 ? 310 : 425,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Animated crossfade cinema backdrop
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 650),
              child: Container(
                key: ValueKey('hero_bg_${widget.isSeries}_$title'),
                width: double.infinity,
                height: double.infinity,
                color: const Color(0xFF0C1018),
                child: (bgUrl != null && bgUrl.startsWith('http'))
                    ? CachedNetworkImage(
                        imageUrl: bgUrl,
                        fit: BoxFit.cover,
                        alignment: const Alignment(0.25, -0.25),
                        errorWidget: (_, _, _) => const SizedBox.shrink(),
                      )
                    : null,
              ),
            ),

            // Left-to-right dark cinema vignette (keeps right side visually rich)
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  stops: [0.0, 0.36, 0.68, 1.0],
                  colors: [
                    Color(0xFA090C11),
                    Color(0xDD090C11),
                    Color(0x55090C11),
                    Color(0x20090C11),
                  ],
                ),
              ),
            ),

            // Bottom seamless melt into obsidian canvas
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.0, 0.55, 0.84, 1.0],
                  colors: [
                    Color(0x45090C11),
                    Colors.transparent,
                    Color(0xC8090C11),
                    Color(0xFF090C11),
                  ],
                ),
              ),
            ),

            // Top-right floating Explorer & Favorites quick pill buttons
            Positioned(
              top: 18,
              right: 28,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _HeroGlassPillButton(
                    icon: Icons.favorite_rounded,
                    iconColor: AppColors.accentLive,
                    label: 'Favoritos',
                    onTap: widget.onOpenFavorites,
                  ),
                  const SizedBox(width: 10),
                  _HeroGlassPillButton(
                    icon: Icons.tune_rounded,
                    iconColor: AppColors.accentCyan,
                    label: 'Explorar y Filtrar',
                    onTap: widget.onOpenExplorerAll,
                  ),
                ],
              ),
            ),

            // Left Content Block (Title, Meta, Multi-Source Ratings, Plot, White Pill CTA)
            Positioned(
              left: 36,
              bottom: 34,
              right: 220,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 660),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Subtle top rank eyebrow
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.18),
                        ),
                      ),
                      child: Text(
                        '#${safeIdx + 1} EN TU CATÁLOGO',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.0,
                          color: Color(0xFFE6EEF8),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Bold Editorial Title
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 38,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.9,
                        height: 1.08,
                        color: Colors.white,
                        shadows: [
                          Shadow(color: Colors.black87, blurRadius: 20),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Genres · Year · Platform
                    if (metaPieces.isNotEmpty)
                      Text(
                        metaPieces.join('  •  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFC8D3E1),
                        ),
                      ),
                    const SizedBox(height: 10),

                    // Multi-Source Rating Breakdown (Average + IMDb + Letterboxd + Votes)
                    MultiSourceRatingBreakdown(
                      compositeRating: rating,
                      imdbRating: imdb,
                      letterboxdRating5: lb5,
                      tmdbRating: tmdb,
                      voteCount: votes,
                      loading: !fetched,
                      compact: true,
                    ),

                    const SizedBox(height: 12),

                    // Synopsis
                    Text(
                      (plot != null && plot.trim().isNotEmpty)
                          ? plot.trim()
                          : 'Descubre este título destacado de tu catálogo con mejora de imagen GPU en tiempo real.',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.8,
                        height: 1.46,
                        color: Color(0xFFB8C4D4),
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Action Buttons (Nuvio iconic white pill CTA + Play + Heart)
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilledButton(
                          onPressed: () {
                            if (movie != null) {
                              widget.onOpenMovieDetail(movie);
                            } else if (series != null) {
                              widget.onOpenSeriesDetail(series);
                            }
                          },
                          style: ButtonStyle(
                            backgroundColor: WidgetStateProperty.all(
                              Colors.white,
                            ),
                            foregroundColor: WidgetStateProperty.all(
                              const Color(0xFF0A0D12),
                            ),
                            side: WidgetStateProperty.resolveWith((states) {
                              if (states.contains(WidgetState.focused)) {
                                return const BorderSide(
                                  color: AppColors.accentCyan,
                                  width: 2.2,
                                );
                              }
                              return BorderSide.none;
                            }),
                            shape: WidgetStateProperty.all(
                              RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(26),
                              ),
                            ),
                            padding: WidgetStateProperty.all(
                              const EdgeInsets.symmetric(
                                horizontal: 26,
                                vertical: 15,
                              ),
                            ),
                          ),
                          child: const Text(
                            'Ver detalles',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (movie != null)
                          OutlinedButton.icon(
                            onPressed: () => widget.onPlayMovie(movie),
                            style: ButtonStyle(
                              backgroundColor: WidgetStateProperty.resolveWith(
                                (states) => states.contains(WidgetState.focused)
                                    ? AppColors.accentCyan
                                        .withValues(alpha: 0.22)
                                    : Colors.white.withValues(alpha: 0.12),
                              ),
                              foregroundColor: WidgetStateProperty.all(
                                Colors.white,
                              ),
                              side: WidgetStateProperty.resolveWith(
                                (states) => BorderSide(
                                  color: states.contains(WidgetState.focused)
                                      ? AppColors.accentCyan
                                      : Colors.white.withValues(alpha: 0.25),
                                  width: states.contains(WidgetState.focused)
                                      ? 1.8
                                      : 1.0,
                                ),
                              ),
                              shape: WidgetStateProperty.all(
                                RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(26),
                                ),
                              ),
                              padding: WidgetStateProperty.all(
                                const EdgeInsets.symmetric(
                                  horizontal: 20,
                                  vertical: 14,
                                ),
                              ),
                            ),
                            icon: const Icon(Icons.play_arrow_rounded, size: 20),
                            label: Text(
                              movie.hasResume ? 'Continuar' : 'Reproducir',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        IconButton(
                          tooltip: isFav
                              ? 'Quitar de favoritos'
                              : 'Añadir a favoritos',
                          onPressed: () {
                            if (movie != null) {
                              widget.onToggleMovieFav(movie);
                            } else if (series != null) {
                              widget.onToggleSeriesFav(series);
                            }
                          },
                          style: ButtonStyle(
                            backgroundColor: WidgetStateProperty.resolveWith(
                              (states) => states.contains(WidgetState.focused)
                                  ? AppColors.accentCyan.withValues(alpha: 0.22)
                                  : Colors.white.withValues(alpha: 0.12),
                            ),
                            side: WidgetStateProperty.resolveWith(
                              (states) => BorderSide(
                                color: states.contains(WidgetState.focused)
                                    ? AppColors.accentCyan
                                    : Colors.white.withValues(alpha: 0.22),
                                width: states.contains(WidgetState.focused)
                                    ? 1.8
                                    : 1.0,
                              ),
                            ),
                            padding: WidgetStateProperty.all(
                              const EdgeInsets.all(11),
                            ),
                          ),
                          icon: Icon(
                            isFav
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 20,
                            color: isFav ? AppColors.accentLive : Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // Bottom-Right Nuvio Carousel Pagination Dots
            if (_count > 1)
              Positioned(
                right: 32,
                bottom: 36,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(_count, (i) {
                    final active = i == safeIdx;
                    return GestureDetector(
                      onTap: () => _goTo(i),
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 240),
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          width: active ? 28 : 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: active
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HeroGlassPillButton extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final VoidCallback onTap;

  const _HeroGlassPillButton({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      onTap: onTap,
      builder: (context, highlighted, focused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: highlighted
              ? const Color(0xFF142238).withValues(alpha: 0.88)
              : const Color(0xFF0A0E15).withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: focused
                ? AppColors.accentCyan
                : Colors.white.withValues(alpha: 0.18),
            width: focused ? 1.8 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: iconColor),
            const SizedBox(width: 7),
            Text(
              label,
              style: const TextStyle(
                fontSize: 12.2,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterDropdownPill<T> extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool active;
  final List<PopupMenuEntry<T>> items;
  final void Function(T) onSelected;

  const _FilterDropdownPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.items,
    required this.onSelected,
  });

  @override
  State<_FilterDropdownPill<T>> createState() => _FilterDropdownPillState<T>();
}

class _FilterDropdownPillState<T> extends State<_FilterDropdownPill<T>> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      onFocusChange: (f) {
        if (_focused != f) setState(() => _focused = f);
      },
      child: PopupMenuButton<T>(
        color: const Color(0xFF161D29),
        onSelected: widget.onSelected,
        itemBuilder: (_) => widget.items,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7.5),
          decoration: BoxDecoration(
            color: _focused
                ? const Color(0xFF17456E)
                : (widget.active
                    ? AppColors.accentCyan.withValues(alpha: 0.16)
                    : Colors.white.withValues(alpha: 0.06)),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: (_focused || widget.active)
                  ? AppColors.accentCyan
                  : Colors.white.withValues(alpha: 0.14),
              width: _focused ? 2.2 : 1,
            ),
            boxShadow: _focused
                ? [
                    BoxShadow(
                      color: AppColors.accentCyan.withValues(alpha: 0.35),
                      blurRadius: 12,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 15,
                color: (_focused || widget.active)
                    ? AppColors.accentCyan
                    : const Color(0xFFAAB8C9),
              ),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12.2,
                  fontWeight: FontWeight.w700,
                  color: (_focused || widget.active)
                      ? Colors.white
                      : const Color(0xFFD0DBE8),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: (_focused || widget.active)
                    ? AppColors.accentCyan
                    : const Color(0xFF8C9CB0),
              ),
            ],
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
          CircularProgressIndicator(color: AppColors.accentCyan),
          SizedBox(height: 16),
          Text(
            'Cargando catálogo de Películas y Series...',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          SizedBox(height: 6),
          Text(
            'Organizando plataformas, géneros y puntuaciones desde tu servidor IPTV',
            style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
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
      child: Container(
        constraints: const BoxConstraints(maxWidth: 460),
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: const Color(0xFF10151F),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isSeries
                  ? Icons.video_library_rounded
                  : Icons.local_movies_rounded,
              size: 48,
              color: AppColors.accentCyan,
            ),
            const SizedBox(height: 14),
            Text(
              isSeries
                  ? 'No se han detectado series en esta lista'
                  : 'No se han detectado películas en esta lista',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Añade una lista M3U con contenido VOD o credenciales Xtream y KromaTV organizará automáticamente tus películas y series por plataforma, género y puntuación.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onOpenPlaylists,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF0A0D12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 12,
                ),
              ),
              icon: const Icon(Icons.playlist_add_rounded),
              label: const Text(
                'Gestionar listas',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
