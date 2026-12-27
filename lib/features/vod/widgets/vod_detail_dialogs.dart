import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_log.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/vod_item.dart';
import '../../../data/services/media_metadata_service.dart';
import '../../../data/services/person_photo_resolver.dart';
import '../../../player/iptv_player_controller.dart';
import '../vod_ambient_color.dart';
import '../vod_detail_logic.dart';
import 'vod_detail_widgets.dart';
import 'vod_poster_card.dart';

Future<bool> loadVodAntiSpoilerPref() async {
  try {
    final prefs = await SharedPreferences.getInstance()
        .timeout(const Duration(milliseconds: 400));
    return prefs.getBool(VodDetailLogic.antiSpoilerPrefKey) ?? false;
  } catch (e, st) {
    AppLog.swallowed(
      'lib/features/vod/widgets/vod_detail_dialogs.dart: anti-spoiler load',
      e,
      st,
    );
    return false;
  }
}

Future<void> saveVodAntiSpoilerPref(bool value) async {
  try {
    final prefs = await SharedPreferences.getInstance()
        .timeout(const Duration(milliseconds: 400));
    await prefs.setBool(VodDetailLogic.antiSpoilerPrefKey, value);
  } catch (e, st) {
    AppLog.swallowed(
      'lib/features/vod/widgets/vod_detail_dialogs.dart: anti-spoiler save',
      e,
      st,
    );
  }
}

/// Full-screen cinematic movie detail for TV / desktop.
class MovieDetailDialog extends ConsumerStatefulWidget {
  final VodItem movie;
  final ValueChanged<VodItem>? onOpenSimilar;

  const MovieDetailDialog({
    super.key,
    required this.movie,
    this.onOpenSimilar,
  });

  @override
  ConsumerState<MovieDetailDialog> createState() => _MovieDetailDialogState();
}

class _MovieDetailDialogState extends ConsumerState<MovieDetailDialog> {
  late VodItem _movie;
  List<VodItem> _similar = const [];
  final FocusNode _playFocus = FocusNode(debugLabel: 'MoviePrimaryPlay');
  final ScrollController _scroll = ScrollController();
  Color _ambientColor = VodDetailPalette.tv.canvas;
  String? _ambientArtUrl;
  VodAmbientColorSubscription _ambientSub = VodAmbientColorSubscription.noop;

  @override
  void initState() {
    super.initState();
    _movie = widget.movie;
    _syncAmbientColor();
    Future.microtask(_bootstrap);
  }

  @override
  void dispose() {
    _ambientSub.dispose();
    _playFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String? _currentArtUrl() => (_movie.backdropUrl?.isNotEmpty ?? false)
      ? _movie.backdropUrl
      : _movie.posterUrl;

  void _syncAmbientColor() {
    final art = _currentArtUrl();
    if (art == _ambientArtUrl) return;
    _ambientArtUrl = art;
    _ambientSub.dispose();
    final fallback = VodDetailPalette.tv.canvas;
    final cached = VodAmbientColorExtractor.cached(art, fallback);
    if (cached != null) {
      _ambientColor = cached;
      return;
    }
    _ambientSub = VodAmbientColorExtractor.resolveUrl(
      art,
      fallbackCanvas: fallback,
      onResolved: (color) {
        if (mounted && _ambientColor != color) {
          setState(() => _ambientColor = color);
        }
      },
    );
  }

  void _revealHero() {
    if (!_scroll.hasClients || _scroll.offset <= 0) return;
    _scroll.animateTo(
      0,
      duration: AppMotion.duration(context, const Duration(milliseconds: 140)),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _bootstrap() async {
    final needsData = !_movie.metadataFetched ||
        _movie.plot == null ||
        _movie.plot!.isEmpty ||
        _movie.castNames == null ||
        _movie.castNames!.isEmpty ||
        MediaMetadataService.needsSpanishLocalization(
          plot: _movie.plot,
          genres: _movie.genres,
        );
    if (needsData) {
      try {
        final enriched = await ref
            .read(kromaControllerProvider.notifier)
            .enrichMovieIfNeeded(_movie, fetchDetailPlot: true);
        if (mounted) {
          setState(() => _movie = enriched);
          _syncAmbientColor();
        }
      } catch (e, st) {
        AppLog.swallowed(
          'lib/features/vod/widgets/vod_detail_dialogs.dart: movie enrich',
          e,
          st,
        );
      }
    }
    await _loadSimilar();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _playFocus.canRequestFocus) _playFocus.requestFocus();
    });
  }

  Future<void> _loadSimilar() async {
    try {
      final repo = ref.read(iptvRepositoryProvider);
      final genre =
          _movie.canonicalGenre != 'Otros' ? _movie.canonicalGenre : null;
      final list = await repo.queryUnifiedMovies(
        playlistId: _movie.playlistId,
        genre: genre,
        limit: 18,
      );
      if (!mounted) return;
      setState(() {
        _similar = VodDetailLogic.similarMovies(list, current: _movie);
      });
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/vod/widgets/vod_detail_dialogs.dart: similar movies',
        e,
        st,
      );
    }
  }

  void _close() => Navigator.of(context).maybePop();

  void _play({bool fromStart = false}) {
    final movie = _movie;
    Navigator.of(context).pop();
    ref.read(kromaControllerProvider.notifier).playVod(
          movie,
          startFromBeginning: fromStart,
        );
  }

  @override
  Widget build(BuildContext context) {
    const palette = VodDetailPalette.tv;
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final size = MediaQuery.sizeOf(context);
    final compact = size.height < 600;
    final heroH = (size.height * (compact ? 0.52 : 0.62))
        .clamp(240.0, 520.0)
        .roundToDouble();
    final art = _currentArtUrl();
    final logoUrl = VodDetailLogic.titleLogoUrl(_movie.imdbId);
    final genresLine = VodDetailLogic.movieGenresLine(_movie);

    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: _ambientColor),
      duration: AppMotion.duration(
        context,
        const Duration(milliseconds: 360),
      ),
      builder: (context, animatedBg, _) {
        final bg = animatedBg ?? palette.canvas;
        return VodDetailFullscreenScaffold(
          canvas: bg,
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _close,
            },
            child: CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: heroH,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          bottom: 2,
                          child: VodDetailArtwork(
                            imageUrl: art,
                            fallbackTitle: _movie.cleanTitle,
                            palette: palette,
                          ),
                        ),
                        VodDetailHeroScrim(
                          palette: palette,
                          ambientColor: bg,
                          horizontalVignette: true,
                        ),
                        Positioned(
                          top: 16,
                          left: 16,
                          child: VodDetailBackButton(
                            palette: palette,
                            ambientColor: bg,
                            onBack: _close,
                          ),
                        ),
                        Positioned(
                          left: 28,
                          right: 28,
                          bottom: 20,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              VodDetailTitleMark(
                                title: _movie.cleanTitle,
                                logoUrl: logoUrl,
                                palette: palette,
                                logoHeight: compact ? 48 : 72,
                                titleSize: compact ? 27 : 32,
                              ),
                              const SizedBox(height: 10),
                              VodDetailMetaRow(
                                items: VodDetailLogic.movieMetaItems(_movie),
                                palette: palette,
                              ),
                              if (genresLine != null) ...[
                                const SizedBox(height: 4),
                                VodDetailGenresLine(
                                  genres: genresLine,
                                  palette: palette,
                                ),
                              ],
                              const SizedBox(height: 8),
                              MultiSourceRatingBreakdown(
                                compositeRating: _movie.rating,
                                imdbRating: _movie.imdbRating,
                                letterboxdRating5: _movie.letterboxdRating,
                                tmdbRating: _movie.tmdbRating,
                                voteCount: _movie.voteCount,
                                loading: !_movie.metadataFetched,
                                compact: compact,
                              ),
                              const SizedBox(height: 14),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  VodDetailActionButton(
                                    label:
                                        VodDetailLogic.moviePrimaryCta(_movie),
                                    icon: Icons.play_arrow_rounded,
                                    palette: palette,
                                    primary: true,
                                    autofocus: true,
                                    ensureVisibleOnFocus: false,
                                    onFocused: _revealHero,
                                    focusNode: _playFocus,
                                    ambientColor: bg,
                                    onTap: () => _play(),
                                  ),
                                  if (_movie.hasResume)
                                    VodDetailActionButton(
                                      label: 'Empezar de cero',
                                      icon: Icons.replay_rounded,
                                      palette: palette,
                                      iconOnly: true,
                                      ensureVisibleOnFocus: false,
                                      onFocused: _revealHero,
                                      ambientColor: bg,
                                      onTap: () => _play(fromStart: true),
                                    ),
                                  VodDetailActionButton(
                                    label: _movie.isFavorite
                                        ? 'Quitar de favoritos'
                                        : 'Añadir a favoritos',
                                    icon: _movie.isFavorite
                                        ? Icons.favorite_rounded
                                        : Icons.favorite_border_rounded,
                                    palette: palette,
                                    iconOnly: true,
                                    active: _movie.isFavorite,
                                    ensureVisibleOnFocus: false,
                                    onFocused: _revealHero,
                                    activeColor: palette.onAirRed,
                                    ambientColor: bg,
                                    onTap: () async {
                                      await ctrl.toggleVodFavorite(_movie);
                                      if (mounted) {
                                        setState(
                                          () => _movie = _movie.copyWith(
                                            isFavorite: !_movie.isFavorite,
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                  VodDetailActionButton(
                                    label: _movie.isWatched
                                        ? 'Marcar como no vista'
                                        : 'Marcar como vista',
                                    icon: _movie.isWatched
                                        ? Icons.check_circle_rounded
                                        : Icons.check_circle_outline_rounded,
                                    palette: palette,
                                    iconOnly: true,
                                    active: _movie.isWatched,
                                    ensureVisibleOnFocus: false,
                                    onFocused: _revealHero,
                                    activeColor: palette.playingGreen,
                                    ambientColor: bg,
                                    onTap: () async {
                                      final updated =
                                          await ctrl.toggleVodWatched(_movie);
                                      if (mounted) {
                                        setState(() => _movie = updated);
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(28, 16, 28, 4),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: VodExpandableSynopsis(
                        text: _movie.plot ?? '',
                        palette: palette,
                        collapsedLines: compact ? 2 : 3,
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: VodCastRail(
                    directors: _movie.directorList,
                    cast: _movie.castList,
                    palette: palette,
                    mediaKey: (_movie.imdbId?.trim().isNotEmpty ?? false)
                        ? _movie.imdbId!.trim()
                        : 'movie:${_movie.normalizedTitle}',
                    imdbId: _movie.imdbId,
                    onSelectPerson: (name) {
                      Navigator.of(context).pop();
                      ctrl.openMovieExplorer(person: name);
                    },
                  ),
                ),
                SliverToBoxAdapter(
                  child: VodSimilarRail(
                    title: 'Títulos similares',
                    itemCount: _similar.length,
                    palette: palette,
                    itemBuilder: (_, idx) {
                      final item = _similar[idx];
                      return VodSimilarPoster(
                        title: item.cleanTitle,
                        posterUrl: item.posterUrl,
                        backdropUrl: item.backdropUrl,
                        logoUrl: VodDetailLogic.titleLogoUrl(item.imdbId),
                        year: item.year,
                        rating: item.rating,
                        genres: item.genres ??
                            (item.canonicalGenre != 'Otros'
                                ? item.canonicalGenre
                                : null),
                        plot: item.plot,
                        palette: palette,
                        onTap: () {
                          if (widget.onOpenSimilar != null) {
                            widget.onOpenSimilar!(item);
                            return;
                          }
                          Navigator.of(context).pushReplacement(
                            PageRouteBuilder<void>(
                              opaque: true,
                              pageBuilder: (_, _, _) =>
                                  MovieDetailDialog(movie: item),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                SliverToBoxAdapter(
                  child: VodTechnicalFooter(
                    items: VodDetailLogic.technicalFooter(
                      title: _movie.title,
                      streamUrl: _movie.streamUrl,
                      runtime: _movie.runtime,
                      durationSec: _movie.durationSec,
                      platform: _movie.platform,
                      imdbId: _movie.imdbId,
                    ),
                    palette: palette,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Full-screen cinematic series detail for TV / desktop.
class SeriesDetailDialog extends ConsumerStatefulWidget {
  final SeriesSummary series;
  final ValueChanged<SeriesSummary>? onOpenSimilar;

  const SeriesDetailDialog({
    super.key,
    required this.series,
    this.onOpenSimilar,
  });

  @override
  ConsumerState<SeriesDetailDialog> createState() => _SeriesDetailDialogState();
}

class _SeriesDetailDialogState extends ConsumerState<SeriesDetailDialog> {
  late SeriesSummary _series;
  List<VodItem> _episodes = const [];
  List<SeriesSummary> _similar = const [];
  int _selectedSeason = 1;
  bool _loadingEpisodes = true;
  String? _episodesError;
  bool _antiSpoiler = false;
  bool _contextMenuOpen = false;
  final FocusNode _primaryPlayFocusNode =
      FocusNode(debugLabel: 'SeriesPrimaryPlayCta');
  final FocusNode _retryFocusNode =
      FocusNode(debugLabel: 'SeriesEpisodesRetry');
  final ScrollController _scroll = ScrollController();
  final ScrollController _episodeScroll = ScrollController();
  Color _ambientColor = VodDetailPalette.tv.canvas;
  String? _ambientArtUrl;
  VodAmbientColorSubscription _ambientSub = VodAmbientColorSubscription.noop;

  @override
  void initState() {
    super.initState();
    _series = widget.series;
    _syncAmbientColor();
    Future.microtask(() => _loadData(showLoading: false));
  }

  @override
  void dispose() {
    _ambientSub.dispose();
    _primaryPlayFocusNode.dispose();
    _retryFocusNode.dispose();
    _scroll.dispose();
    _episodeScroll.dispose();
    super.dispose();
  }

  String? _currentArtUrl() => (_series.backdropUrl?.isNotEmpty ?? false)
      ? _series.backdropUrl
      : _series.posterUrl;

  void _syncAmbientColor() {
    final art = _currentArtUrl();
    if (art == _ambientArtUrl) return;
    _ambientArtUrl = art;
    _ambientSub.dispose();
    final fallback = VodDetailPalette.tv.canvas;
    final cached = VodAmbientColorExtractor.cached(art, fallback);
    if (cached != null) {
      _ambientColor = cached;
      return;
    }
    _ambientSub = VodAmbientColorExtractor.resolveUrl(
      art,
      fallbackCanvas: fallback,
      onResolved: (color) {
        if (mounted && _ambientColor != color) {
          setState(() => _ambientColor = color);
        }
      },
    );
  }

  void _revealHero() {
    if (!_scroll.hasClients || _scroll.offset <= 0) return;
    _scroll.animateTo(
      0,
      duration: AppMotion.duration(context, const Duration(milliseconds: 140)),
      curve: Curves.easeOutCubic,
    );
  }

  String _formatEpisodesError(Object error) {
    final text = error.toString().replaceFirst('Exception: ', '').trim();
    if (text.isEmpty || text.contains('Exception:')) {
      return 'No se pudieron cargar los episodios. Comprueba tu conexión e inténtalo de nuevo.';
    }
    return text;
  }

  void _focusNodeSoon(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (node.canRequestFocus) node.requestFocus();
    });
  }

  Future<void> _loadData({bool showLoading = true}) async {
    if (showLoading && mounted) {
      setState(() {
        _loadingEpisodes = true;
        _episodesError = null;
      });
    }
    unawaited(() async {
      final pref = await loadVodAntiSpoilerPref();
      if (mounted) setState(() => _antiSpoiler = pref);
    }());
    final repo = ref.read(iptvRepositoryProvider);
    try {
      final eps = await repo.getEpisodesForSeries(
        _series.seriesName,
        playlistId: _series.playlistId,
        seriesSummary: _series,
      );
      if (!mounted) return;
      if (eps.isEmpty) {
        setState(() {
          _episodes = const [];
          _loadingEpisodes = false;
          _episodesError =
              'No hay episodios disponibles para esta serie. Vuelve a intentarlo.';
        });
        _focusNodeSoon(_retryFocusNode);
      } else {
        final ordered = VodSeriesProgressHelper.sortEpisodes(eps);
        final seasons = VodDetailLogic.seasonsOf(ordered);
        final primaryEp =
            VodSeriesProgressHelper.resolveSeriesPrimaryPlayEpisode(ordered);
        final defaultSeason = primaryEp != null
            ? primaryEp.effectiveSeasonNumber
            : (seasons.isNotEmpty ? seasons.first : 1);
        setState(() {
          _episodes = ordered;
          _selectedSeason = defaultSeason;
          _loadingEpisodes = false;
          _episodesError = null;
        });
        _focusNodeSoon(_primaryPlayFocusNode);
        _scrollToPrimaryEpisode(primaryEp, defaultSeason);
        unawaited(_localizeEpisodesInBackground(ordered));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _episodes = const [];
        _loadingEpisodes = false;
        _episodesError = _formatEpisodesError(e);
      });
      _focusNodeSoon(_retryFocusNode);
    }
    unawaited(PersonPhotoResolver.instance.prefetchSeriesCast(_series.seriesName));
    final needsCast = !_series.metadataFetched ||
        _series.castNames == null ||
        _series.castNames!.isEmpty ||
        MediaMetadataService.needsSpanishLocalization(
          plot: _series.plot,
          genres: _series.genres,
        );
    if (needsCast) {
      try {
        final enriched = await ref
            .read(kromaControllerProvider.notifier)
            .enrichSeriesIfNeeded(_series, fetchCastIfMissing: true);
        if (mounted) {
          setState(() => _series = enriched);
          _syncAmbientColor();
        }
      } catch (e, st) {
        AppLog.swallowed(
          'lib/features/vod/widgets/vod_detail_dialogs.dart: swallowed error',
          e,
          st,
        );
      }
    }
    await _loadSimilar();
  }

  Future<void> _localizeEpisodesInBackground(List<VodItem> ordered) async {
    final needsAny = ordered.any(
      (e) =>
          (e.plot?.trim().isNotEmpty ?? false) &&
          !MediaMetadataService.looksLikeSpanish(e.plot),
    );
    if (!needsAny) return;
    try {
      final localized = await ref
          .read(iptvRepositoryProvider)
          .localizeEpisodesToSpanish(ordered);
      if (mounted) {
        setState(() => _episodes = localized);
      }
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/vod/widgets/vod_detail_dialogs.dart: episode localize',
        e,
        st,
      );
    }
  }

  void _scrollToPrimaryEpisode(VodItem? primary, int season) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_episodeScroll.hasClients) return;
      final seasonEps = VodDetailLogic.episodesForSeason(
        _episodes,
        season,
        alreadySorted: true,
      );
      final index = VodDetailLogic.indexOfEpisode(seasonEps, primary);
      final offset = (index * 262.0).clamp(
        0.0,
        _episodeScroll.position.maxScrollExtent,
      );
      _episodeScroll.jumpTo(offset);
    });
  }

  Future<void> _loadSimilar() async {
    try {
      final repo = ref.read(iptvRepositoryProvider);
      final genre =
          _series.canonicalGenre != 'Otros' ? _series.canonicalGenre : null;
      final list = await repo.queryUnifiedSeries(
        playlistId: _series.playlistId,
        genre: genre,
        limit: 18,
      );
      if (!mounted) return;
      setState(() {
        _similar = VodDetailLogic.similarSeries(list, current: _series);
      });
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/vod/widgets/vod_detail_dialogs.dart: similar series',
        e,
        st,
      );
    }
  }

  Future<void> _applyWatchedState(
    List<VodItem> targets, {
    required bool watched,
  }) async {
    if (targets.isEmpty) return;
    final updated = await ref
        .read(kromaControllerProvider.notifier)
        .setEpisodesWatched(
          targets,
          watched: watched,
          seriesName: _series.seriesName,
          playlistId: _series.playlistId,
          allSeriesEpisodes: _episodes,
        );
    if (mounted) {
      setState(() => _episodes = updated);
    }
  }

  Future<void> _showEpisodeWatchedMenu(VodItem ep) async {
    if (_contextMenuOpen || !mounted) return;
    _contextMenuOpen = true;
    bool? watchedChoice;
    try {
      watchedChoice = await showDialog<bool>(
        context: context,
        barrierColor: Colors.black54,
        builder: (_) => _WatchedActionDialog(
          title: ep.episodeCode,
          subtitle: ep.title,
          actions: [
            if (!ep.isWatched)
              const _WatchedActionOption(
                label: 'Marcar como visto',
                icon: Icons.check_circle_outline_rounded,
                accentColor: AppColors.playingGreen,
                watchedResult: true,
              )
            else
              const _WatchedActionOption(
                label: 'Marcar como no visto',
                icon: Icons.remove_done_rounded,
                accentColor: AppColors.inkSecondary,
                watchedResult: false,
              ),
          ],
        ),
      );
    } finally {
      _contextMenuOpen = false;
    }
    if (watchedChoice != null && mounted) {
      await _applyWatchedState([ep], watched: watchedChoice);
    }
  }

  Future<void> _showSeasonWatchedMenu(
    int seasonNumber,
    List<VodItem> seasonEps,
  ) async {
    if (_contextMenuOpen || seasonEps.isEmpty || !mounted) return;
    final watchedCount = seasonEps.where((e) => e.isWatched).length;
    final hasUnwatched = watchedCount < seasonEps.length;
    final hasWatched = watchedCount > 0;
    if (!hasUnwatched && !hasWatched) return;

    _contextMenuOpen = true;
    bool? watchedChoice;
    try {
      watchedChoice = await showDialog<bool>(
        context: context,
        barrierColor: Colors.black54,
        builder: (_) => _WatchedActionDialog(
          title: 'Temporada $seasonNumber',
          subtitle: '$watchedCount/${seasonEps.length} episodios vistos',
          actions: [
            if (hasUnwatched)
              _WatchedActionOption(
                label: 'Marcar temporada $seasonNumber como vista',
                icon: Icons.done_all_rounded,
                accentColor: AppColors.playingGreen,
                watchedResult: true,
              ),
            if (hasWatched)
              _WatchedActionOption(
                label: 'Marcar temporada $seasonNumber como no vista',
                icon: Icons.remove_done_rounded,
                accentColor: AppColors.inkSecondary,
                watchedResult: false,
              ),
          ],
        ),
      );
    } finally {
      _contextMenuOpen = false;
    }
    if (watchedChoice != null && mounted) {
      await _applyWatchedState(seasonEps, watched: watchedChoice);
    }
  }

  void _close() => Navigator.of(context).maybePop();

  @override
  Widget build(BuildContext context) {
    const palette = VodDetailPalette.tv;
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final seasons = VodDetailLogic.seasonsOf(_episodes);
    final seasonEpisodes = VodDetailLogic.episodesForSeason(
      _episodes,
      _selectedSeason,
      alreadySorted: true,
    );
    final primaryEpisode =
        VodSeriesProgressHelper.resolveSeriesPrimaryPlayEpisode(
      _episodes,
      alreadySorted: true,
    );
    final hasProgress = VodDetailLogic.seriesHasWatchProgress(_episodes);
    final primaryPlayLabel = VodDetailLogic.seriesPrimaryCta(
      primaryEpisode,
      hasWatchProgress: hasProgress,
    );
    final size = MediaQuery.sizeOf(context);
    final compact = size.height < 600 ||
        MediaQuery.textScalerOf(context).scale(1) > 1.25;
    final heroH = (size.height * (compact ? 0.46 : 0.48))
        .clamp(210.0, 420.0)
        .roundToDouble();
    final art = _currentArtUrl();
    final logoUrl = VodDetailLogic.titleLogoUrl(_series.imdbId);
    final genresLine = VodDetailLogic.seriesGenresLine(_series);
    final seasonFullyWatched = seasonEpisodes.isNotEmpty &&
        seasonEpisodes.every((e) => e.isWatched);

    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: _ambientColor),
      duration: AppMotion.duration(
        context,
        const Duration(milliseconds: 360),
      ),
      builder: (context, animatedBg, _) {
        final bg = animatedBg ?? palette.canvas;
        return VodDetailFullscreenScaffold(
          canvas: bg,
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _close,
            },
            child: CustomScrollView(
              key: const ValueKey('series_detail_scroll'),
              controller: _scroll,
              slivers: [
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: heroH,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          bottom: 2,
                          child: VodDetailArtwork(
                            imageUrl: art,
                            fallbackTitle: _series.seriesName,
                            palette: palette,
                            fallbackIcon: Icons.live_tv_rounded,
                          ),
                        ),
                        VodDetailHeroScrim(
                          palette: palette,
                          ambientColor: bg,
                          horizontalVignette: true,
                        ),
                        Positioned(
                          top: 16,
                          left: 16,
                          child: VodDetailBackButton(
                            palette: palette,
                            ambientColor: bg,
                            onBack: _close,
                          ),
                        ),
                        Positioned(
                          left: 28,
                          right: 28,
                          bottom: 12,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              VodDetailTitleMark(
                                title: _series.seriesName,
                                logoUrl: logoUrl,
                                palette: palette,
                                logoHeight: compact ? 36 : 64,
                                titleSize: compact ? 22 : 32,
                              ),
                              const SizedBox(height: 8),
                              VodDetailMetaRow(
                                items: VodDetailLogic.seriesMetaItems(
                                  _series,
                                  seasonCount: seasons.length,
                                  episodeCount: _episodes.length,
                                ),
                                palette: palette,
                              ),
                              if (genresLine != null) ...[
                                const SizedBox(height: 4),
                                VodDetailGenresLine(
                                  genres: genresLine,
                                  palette: palette,
                                ),
                              ],
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  if (primaryEpisode != null)
                                    VodDetailActionButton(
                                      label: primaryPlayLabel,
                                      icon: Icons.play_arrow_rounded,
                                      palette: palette,
                                      primary: true,
                                      autofocus: true,
                                      ensureVisibleOnFocus: false,
                                      onFocused: _revealHero,
                                      focusNode: _primaryPlayFocusNode,
                                      ambientColor: bg,
                                      onTap: () {
                                        Navigator.of(context).pop();
                                        ctrl.playVod(
                                          primaryEpisode,
                                          seriesEpisodes: _episodes,
                                        );
                                      },
                                    ),
                                  if (primaryEpisode != null &&
                                      primaryEpisode.hasResume)
                                    VodDetailActionButton(
                                      label: 'Empezar de cero',
                                      icon: Icons.replay_rounded,
                                      palette: palette,
                                      iconOnly: true,
                                      ensureVisibleOnFocus: false,
                                      onFocused: _revealHero,
                                      ambientColor: bg,
                                      onTap: () {
                                        Navigator.of(context).pop();
                                        ctrl.playVod(
                                          primaryEpisode,
                                          seriesEpisodes: _episodes,
                                          startFromBeginning: true,
                                        );
                                      },
                                    ),
                                  VodDetailActionButton(
                                    label: _series.isFavorite
                                        ? 'Quitar de favoritos'
                                        : 'Añadir a favoritos',
                                    icon: _series.isFavorite
                                        ? Icons.favorite_rounded
                                        : Icons.favorite_border_rounded,
                                    palette: palette,
                                    iconOnly: true,
                                    active: _series.isFavorite,
                                    ensureVisibleOnFocus: false,
                                    onFocused: _revealHero,
                                    activeColor: palette.onAirRed,
                                    ambientColor: bg,
                                    onTap: () async {
                                      await ctrl.toggleSeriesFavorite(_series);
                                      if (mounted) {
                                        setState(
                                          () => _series = _series.copyWith(
                                            isFavorite: !_series.isFavorite,
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                  if (seasonEpisodes.isNotEmpty)
                                    VodDetailActionButton(
                                      label: seasonFullyWatched
                                          ? 'Marcar temporada como no vista'
                                          : 'Marcar temporada como vista',
                                      icon: seasonFullyWatched
                                          ? Icons.check_circle_rounded
                                          : Icons.done_all_rounded,
                                      palette: palette,
                                      iconOnly: true,
                                      active: seasonFullyWatched,
                                      ensureVisibleOnFocus: false,
                                      onFocused: _revealHero,
                                      activeColor: palette.playingGreen,
                                      ambientColor: bg,
                                      onTap: () => _applyWatchedState(
                                        seasonEpisodes,
                                        watched: !seasonFullyWatched,
                                      ),
                                    ),
                                  VodDetailActionButton(
                                    label: _antiSpoiler
                                        ? 'Desactivar modo anti-spoiler'
                                        : 'Activar modo anti-spoiler',
                                    icon: _antiSpoiler
                                        ? Icons.visibility_off_rounded
                                        : Icons.visibility_rounded,
                                    palette: palette,
                                    iconOnly: true,
                                    active: _antiSpoiler,
                                    ensureVisibleOnFocus: false,
                                    onFocused: _revealHero,
                                    ambientColor: bg,
                                    onTap: () async {
                                      final next = !_antiSpoiler;
                                      setState(() => _antiSpoiler = next);
                                      await saveVodAntiSpoilerPref(next);
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (seasons.isNotEmpty)
                  SliverToBoxAdapter(
                    child: VodSeasonTabs(
                      seasons: seasons,
                      selectedSeason: _selectedSeason,
                      episodes: _episodes,
                      palette: palette,
                      onSelectSeason: (s) {
                        if (_selectedSeason == s) return;
                        setState(() => _selectedSeason = s);
                        _scrollToPrimaryEpisode(
                          VodSeriesProgressHelper
                              .resolveSeriesPrimaryPlayEpisode(
                            VodDetailLogic.episodesForSeason(
                              _episodes,
                              s,
                              alreadySorted: true,
                            ),
                            alreadySorted: true,
                          ),
                          s,
                        );
                      },
                      onSeasonMenu: _showSeasonWatchedMenu,
                    ),
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: compact ? 144 : 156,
                    child: _loadingEpisodes
                        ? const Center(
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.ink,
                            ),
                          )
                        : _episodesError != null
                            ? _buildEpisodesError()
                            : FocusTraversalGroup(
                                child: ListView.separated(
                                  key: const ValueKey('series_episodes_list'),
                                  controller: _episodeScroll,
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    6,
                                    20,
                                    6,
                                  ),
                                  itemCount: seasonEpisodes.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 10),
                                  itemBuilder: (context, idx) {
                                    final ep = seasonEpisodes[idx];
                                    return VodEpisodeCard(
                                      episode: ep,
                                      palette: palette,
                                      antiSpoiler: _antiSpoiler,
                                      onPlay: () {
                                        Navigator.of(context).pop();
                                        ctrl.playVod(
                                          ep,
                                          seriesEpisodes: _episodes,
                                        );
                                      },
                                      onToggleWatched: () => _applyWatchedState(
                                        [ep],
                                        watched: !ep.isWatched,
                                      ),
                                      onWatchedMenu: () =>
                                          _showEpisodeWatchedMenu(ep),
                                    );
                                  },
                                ),
                              ),
                  ),
                ),
                if (_series.plot?.trim().isNotEmpty ?? false)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(28, 12, 28, 4),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: VodExpandableSynopsis(
                          text: _series.plot!,
                          palette: palette,
                          collapsedLines: compact ? 2 : 3,
                        ),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: VodCastRail(
                    directors: _series.directorList,
                    cast: _series.castList,
                    palette: palette,
                    mediaKey: (_series.imdbId?.trim().isNotEmpty ?? false)
                        ? _series.imdbId!.trim()
                        : 'series:${_series.normalizedTitle}',
                    imdbId: _series.imdbId,
                    seriesTitle: _series.seriesName,
                    onSelectPerson: (name) {
                      Navigator.of(context).pop();
                      ctrl.openSeriesExplorer(person: name);
                    },
                  ),
                ),
                SliverToBoxAdapter(
                  child: VodSimilarRail(
                    title: 'Series similares',
                    itemCount: _similar.length,
                    palette: palette,
                    itemBuilder: (_, idx) {
                      final item = _similar[idx];
                      return VodSimilarPoster(
                        title: item.seriesName,
                        posterUrl: item.posterUrl,
                        backdropUrl: item.backdropUrl,
                        logoUrl: VodDetailLogic.titleLogoUrl(item.imdbId),
                        year: item.year,
                        rating: item.rating,
                        genres: item.genres ??
                            (item.canonicalGenre != 'Otros'
                                ? item.canonicalGenre
                                : null),
                        plot: item.plot,
                        palette: palette,
                        onTap: () {
                          if (widget.onOpenSimilar != null) {
                            widget.onOpenSimilar!(item);
                            return;
                          }
                          Navigator.of(context).pushReplacement(
                            PageRouteBuilder<void>(
                              opaque: true,
                              pageBuilder: (_, _, _) =>
                                  SeriesDetailDialog(series: item),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                SliverToBoxAdapter(
                  child: VodTechnicalFooter(
                    items: VodDetailLogic.technicalFooter(
                      title: _series.seriesName,
                      streamUrl: primaryEpisode?.streamUrl ?? '',
                      platform: _series.platform,
                      imdbId: _series.imdbId,
                    ),
                    palette: palette,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildEpisodesError() {
    final message = _episodesError ??
        'No se pudieron cargar los episodios. Inténtalo de nuevo.';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: FocusTraversalGroup(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 34,
                color: AppColors.signalAmber,
              ),
              const SizedBox(height: 10),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: AppColors.inkSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  TvFocusable(
                    focusNode: _retryFocusNode,
                    onTap: () {
                      _loadData();
                    },
                    builder: (context, highlighted, focused) =>
                        AnimatedContainer(
                      duration: const Duration(milliseconds: 110),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: focused ? Colors.white : AppColors.ink,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(
                          color:
                              focused ? AppColors.focusRing : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.refresh_rounded,
                            size: 17,
                            color: AppColors.canvas,
                          ),
                          SizedBox(width: 6),
                          Text(
                            'Reintentar',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.canvas,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  TvFocusable(
                    onTap: () => Navigator.of(context).pop(),
                    builder: (context, highlighted, focused) =>
                        AnimatedContainer(
                      duration: const Duration(milliseconds: 110),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: focused
                            ? AppColors.surfaceLift
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(
                          color: focused
                              ? AppColors.focusRing
                              : AppColors.hairlineStrong,
                          width: 1.5,
                        ),
                      ),
                      child: const Text(
                        'Cerrar',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WatchedActionOption {
  final String label;
  final IconData icon;
  final Color accentColor;
  final bool watchedResult;

  const _WatchedActionOption({
    required this.label,
    required this.icon,
    required this.accentColor,
    required this.watchedResult,
  });
}

class _WatchedActionDialog extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<_WatchedActionOption> actions;

  const _WatchedActionDialog({
    required this.title,
    required this.subtitle,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 390,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(color: AppColors.hairlineStrong),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.7),
                blurRadius: 28,
              ),
            ],
          ),
          child: FocusTraversalGroup(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: AppFonts.display,
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
                if (subtitle.trim().isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.inkSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                const Divider(height: 1, color: AppColors.hairline),
                const SizedBox(height: 10),
                for (var i = 0; i < actions.length; i++) ...[
                  TvFocusable(
                    autofocus: i == 0,
                    ensureVisibleOnFocus: false,
                    onTap: () =>
                        Navigator.of(context).pop(actions[i].watchedResult),
                    builder: (context, highlighted, focused) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: focused
                            ? AppColors.surfaceLift
                            : (highlighted
                                ? AppColors.ink.withValues(alpha: 0.05)
                                : Colors.transparent),
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(
                          color: focused
                              ? AppColors.focusRing
                              : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            actions[i].icon,
                            size: 18,
                            color: focused
                                ? actions[i].accentColor
                                : actions[i].accentColor.withValues(alpha: 0.9),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              actions[i].label,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight:
                                    focused ? FontWeight.w600 : FontWeight.w500,
                                color: AppColors.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                TvFocusable(
                  ensureVisibleOnFocus: false,
                  onTap: () => Navigator.of(context).pop(),
                  builder: (context, highlighted, focused) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: focused
                          ? AppColors.surfaceLift
                          : (highlighted
                              ? AppColors.ink.withValues(alpha: 0.04)
                              : Colors.transparent),
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(
                        color:
                            focused ? AppColors.focusRing : Colors.transparent,
                        width: 1.5,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.close_rounded,
                          size: 17,
                          color: focused ? AppColors.ink : AppColors.inkMuted,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'Cancelar',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight:
                                focused ? FontWeight.w600 : FontWeight.w500,
                            color: focused
                                ? AppColors.ink
                                : AppColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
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
