import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/channel_name_normalizer.dart';
import '../../../core/utils/platform_capabilities.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/vod_item.dart';
import '../../../player/iptv_player_controller.dart';
import 'vod_poster_card.dart';
import '../../../core/utils/app_log.dart';

/// Clean Cinema Detail Modal for Movies (zero chip boxes, unboxed ratings).
class MovieDetailDialog extends ConsumerStatefulWidget {
  final VodItem movie;

  const MovieDetailDialog({super.key, required this.movie});

  @override
  ConsumerState<MovieDetailDialog> createState() => _MovieDetailDialogState();
}

class _MovieDetailDialogState extends ConsumerState<MovieDetailDialog> {
  late VodItem _movie;

  @override
  void initState() {
    super.initState();
    _movie = widget.movie;
    final needsData = !_movie.metadataFetched ||
        _movie.plot == null ||
        _movie.plot!.isEmpty ||
        _movie.castNames == null ||
        _movie.castNames!.isEmpty;
    if (needsData) {
      Future.microtask(() async {
        final enriched = await ref
            .read(kromaControllerProvider.notifier)
            .enrichMovieIfNeeded(_movie, fetchDetailPlot: true);
        if (mounted) setState(() => _movie = enriched);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final badge = ChannelNameNormalizer.extractBadgeFromName(_movie.title);
    final screen = MediaQuery.sizeOf(context);
    final modalW = (screen.width - 40).clamp(320.0, 780.0);
    final modalMaxH = (screen.height - 32).clamp(340.0, 610.0);

    final metaItems = <String>[
      if (_movie.year != null) '${_movie.year}',
      if (_movie.runtime != null && _movie.runtime!.isNotEmpty) _movie.runtime!,
      if (_movie.platform != 'Otros') _movie.platform,
      if (_movie.genres != null && _movie.genres!.isNotEmpty)
        _movie.genres!
      else if (_movie.canonicalGenre != 'Otros')
        _movie.canonicalGenre,
    ];

    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: modalW,
          constraints: BoxConstraints(maxHeight: modalMaxH),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.hairlineStrong),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.72),
                blurRadius: 36,
              ),
            ],
          ),
          child: Stack(
            children: [
              if (_movie.backdropUrl != null &&
                  _movie.backdropUrl!.startsWith('http'))
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: 230,
                  child: CachedNetworkImage(
                    imageUrl: _movie.backdropUrl!,
                    fit: BoxFit.cover,
                    memCacheWidth: PlatformCapabilities.isAndroid ? 640 : 1024,
                    fadeInDuration: PlatformCapabilities.isAndroid
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    fadeOutDuration: Duration.zero,
                    errorWidget: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.0, 0.44, 1.0],
                      colors: [
                        AppColors.surface.withValues(alpha: 0.72),
                        AppColors.surface.withValues(alpha: 0.96),
                        AppColors.surface,
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(26),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 204,
                        height: 306,
                        child: (_movie.posterUrl != null &&
                                _movie.posterUrl!.startsWith('http'))
                            ? CachedNetworkImage(
                                imageUrl: _movie.posterUrl!,
                                fit: BoxFit.cover,
                                memCacheWidth:
                                    PlatformCapabilities.isAndroid ? 260 : 400,
                                fadeInDuration: PlatformCapabilities.isAndroid
                                    ? Duration.zero
                                    : const Duration(milliseconds: 160),
                                fadeOutDuration: Duration.zero,
                                errorWidget: (_, _, _) => _posterPlaceholder(),
                              )
                            : _posterPlaceholder(),
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(
                                  _movie.cleanTitle,
                                  style: const TextStyle(
                                    fontFamily: AppFonts.display,
                                    fontSize: 32,
                                    fontWeight: FontWeight.w700,
                                    height: 1.05,
                                    color: AppColors.ink,
                                  ),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close_rounded, size: 20),
                                color: AppColors.inkSecondary,
                                onPressed: () => Navigator.of(context).pop(),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),

                          // Single unboxed metadata strip (replaces all _InfoChips)
                          Wrap(
                            spacing: 14,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ...metaItems.map(
                                (item) => Text(
                                  item,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                    color: AppColors.inkSecondary,
                                  ),
                                ),
                              ),
                              if (badge != null)
                                Text(
                                  badge,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.signalAmber,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),

                          MultiSourceRatingBreakdown(
                            compositeRating: _movie.rating,
                            imdbRating: _movie.imdbRating,
                            letterboxdRating5: _movie.letterboxdRating,
                            tmdbRating: _movie.tmdbRating,
                            voteCount: _movie.voteCount,
                            loading: !_movie.metadataFetched,
                          ),
                          const SizedBox(height: 16),

                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 205),
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    (_movie.plot != null &&
                                            _movie.plot!.trim().isNotEmpty)
                                        ? _movie.plot!.trim()
                                        : 'Sin sinopsis disponible.',
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      height: 1.5,
                                      color: AppColors.inkSecondary,
                                    ),
                                  ),
                                  if (_movie.directorList.isNotEmpty ||
                                      _movie.castList.isNotEmpty) ...[
                                    const SizedBox(height: 14),
                                    _CreditsSection(
                                      directors: _movie.directorList,
                                      cast: _movie.castList,
                                      onSelectPerson: (name) {
                                        Navigator.of(context).pop();
                                        ctrl.openMovieExplorer(person: name);
                                      },
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),

                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                autofocus: true,
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  ctrl.playVod(_movie);
                                },
                                icon: const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 20,
                                ),
                                label: Text(
                                  _movie.hasResume
                                      ? 'Continuar (${_fmtSec(_movie.resumePositionSec)})'
                                      : 'Reproducir',
                                ),
                              ),
                              if (_movie.hasResume)
                                OutlinedButton.icon(
                                  onPressed: () {
                                    Navigator.of(context).pop();
                                    ctrl.playVod(
                                      _movie,
                                      startFromBeginning: true,
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.replay_rounded,
                                    size: 17,
                                  ),
                                  label: const Text('Desde el inicio'),
                                ),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  await ctrl.toggleVodFavorite(_movie);
                                  if (mounted) {
                                    setState(
                                      () => _movie = _movie.copyWith(
                                        isFavorite: !_movie.isFavorite,
                                      ),
                                    );
                                  }
                                },
                                icon: Icon(
                                  _movie.isFavorite
                                      ? Icons.favorite_rounded
                                      : Icons.favorite_border_rounded,
                                  size: 17,
                                  color: _movie.isFavorite
                                      ? AppColors.onAirRed
                                      : AppColors.inkSecondary,
                                ),
                                label: Text(
                                  _movie.isFavorite ? 'En favoritos' : 'Favorito',
                                ),
                              ),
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
      ),
    );
  }

  Widget _posterPlaceholder() => Container(
        color: AppColors.surfaceElevated,
        child: const Icon(
          Icons.movie_rounded,
          size: 42,
          color: AppColors.inkMuted,
        ),
      );

  String _fmtSec(int sec) {
    final d = Duration(seconds: sec);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}

/// Clean Series Detail Modal: unboxed metadata, underline season tabs, flat hairline episode list.
class SeriesDetailDialog extends ConsumerStatefulWidget {
  final SeriesSummary series;

  const SeriesDetailDialog({super.key, required this.series});

  @override
  ConsumerState<SeriesDetailDialog> createState() => _SeriesDetailDialogState();
}

class _SeriesDetailDialogState extends ConsumerState<SeriesDetailDialog> {
  late SeriesSummary _series;
  List<VodItem> _episodes = const [];
  int _selectedSeason = 1;
  bool _loadingEpisodes = true;
  String? _episodesError;
  bool _contextMenuOpen = false;
  final FocusNode _firstEpisodeFocusNode =
      FocusNode(debugLabel: 'FirstSeriesEpisode');
  final FocusNode _primaryPlayFocusNode =
      FocusNode(debugLabel: 'SeriesPrimaryPlayCta');
  final FocusNode _retryFocusNode =
      FocusNode(debugLabel: 'SeriesEpisodesRetry');

  @override
  void initState() {
    super.initState();
    _series = widget.series;
    Future.microtask(() => _loadData(showLoading: false));
  }

  @override
  void dispose() {
    _firstEpisodeFocusNode.dispose();
    _primaryPlayFocusNode.dispose();
    _retryFocusNode.dispose();
    super.dispose();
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

  bool _isCompactLayout(BuildContext context) {
    final mq = MediaQuery.maybeOf(context);
    if (mq == null) return false;
    return mq.size.height < 600 || mq.textScaler.scale(1.0) > 1.25;
  }

  void _focusPrimaryOrEpisode() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final compact = _isCompactLayout(context);
      if (!compact && _primaryPlayFocusNode.canRequestFocus) {
        _primaryPlayFocusNode.requestFocus();
      } else if (_firstEpisodeFocusNode.canRequestFocus) {
        _firstEpisodeFocusNode.requestFocus();
      } else if (_primaryPlayFocusNode.canRequestFocus) {
        _primaryPlayFocusNode.requestFocus();
      }
    });
  }

  Future<void> _loadData({bool showLoading = true}) async {
    if (showLoading && mounted) {
      setState(() {
        _loadingEpisodes = true;
        _episodesError = null;
      });
    }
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
        final seasons = eps.map((e) => e.seasonNumber ?? 1).toSet().toList()
          ..sort();
        final primaryEp =
            VodSeriesProgressHelper.resolveSeriesPrimaryPlayEpisode(eps);
        final defaultSeason = primaryEp != null
            ? (primaryEp.seasonNumber ?? 1)
            : (seasons.isNotEmpty ? seasons.first : 1);
        setState(() {
          _episodes = eps;
          _selectedSeason = defaultSeason;
          _loadingEpisodes = false;
          _episodesError = null;
        });
        _focusPrimaryOrEpisode();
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
    final needsCast =
        !_series.metadataFetched ||
        _series.castNames == null ||
        _series.castNames!.isEmpty;
    if (needsCast) {
      try {
        final enriched = await ref
            .read(kromaControllerProvider.notifier)
            .enrichSeriesIfNeeded(_series, fetchCastIfMissing: true);
        if (mounted) setState(() => _series = enriched);
      } catch (e, st) {
        AppLog.swallowed('lib/features/vod/widgets/vod_detail_dialogs.dart: swallowed error', e, st);
        // Metadata enrichment is best-effort and must not block episodes.
      }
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

  @override
  Widget build(BuildContext context) {
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final seasons = _episodes.map((e) => e.seasonNumber ?? 1).toSet().toList()
      ..sort();
    final seasonEpisodes = _episodes
        .where((e) => (e.seasonNumber ?? 1) == _selectedSeason)
        .toList();
    final primaryEpisode =
        VodSeriesProgressHelper.resolveSeriesPrimaryPlayEpisode(_episodes);
    final hasAnyWatched = _episodes.any((e) => e.isWatched);
    final primaryPlayLabel = primaryEpisode == null
        ? null
        : (primaryEpisode.hasResume
            ? 'Continuar ${primaryEpisode.episodeCode}'
            : (hasAnyWatched && !primaryEpisode.isWatched
                ? 'Siguiente: ${primaryEpisode.episodeCode}'
                : 'Reproducir ${primaryEpisode.episodeCode}'));
    final mediaQuery = MediaQuery.of(context);
    final screen = mediaQuery.size;
    final scaledText = mediaQuery.textScaler.scale(1.0);
    final compactLayout = screen.height < 600 || scaledText > 1.25;
    final modalW = (screen.width - 40).clamp(320.0, 820.0);
    final modalH = (screen.height - 32).clamp(320.0, 620.0);
    final headerMaxHeight = (modalH * (compactLayout ? 0.42 : 0.56))
        .clamp(112.0, compactLayout ? 216.0 : 352.0);
    final posterWidth = compactLayout ? 68.0 : 108.0;
    final posterHeight = compactLayout ? 98.0 : 158.0;

    final seasonCountText = _episodes.isNotEmpty
        ? '${seasons.length} ${seasons.length == 1 ? "temporada" : "temporadas"}, ${_episodes.length} episodios'
        : (_series.episodeCount > 0
            ? '${_series.seasonCount} temp., ${_series.episodeCount} ep.'
            : null);

    final metaItems = <String>[
      if (_series.year != null) '${_series.year}',
      ?seasonCountText,
      if (_series.platform != 'Otros') _series.platform,
      if (_series.genres != null && _series.genres!.isNotEmpty)
        _series.genres!
      else if (_series.canonicalGenre != 'Otros')
        _series.canonicalGenre,
    ];

    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: modalW,
          height: modalH,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.hairlineStrong),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.72),
                blurRadius: 36,
              ),
            ],
          ),
          child: Column(
            children: [
              // Top Summary Header (scrollable & height-capped on short TV screens)
              Container(
                constraints: BoxConstraints(maxHeight: headerMaxHeight),
                padding: compactLayout
                    ? const EdgeInsets.fromLTRB(16, 12, 12, 10)
                    : const EdgeInsets.fromLTRB(24, 22, 20, 18),
                decoration: const BoxDecoration(
                  color: AppColors.surface,
                  border: Border(bottom: BorderSide(color: AppColors.hairline)),
                ),
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: posterWidth,
                          height: posterHeight,
                          child: (_series.posterUrl != null &&
                                  _series.posterUrl!.startsWith('http'))
                              ? CachedNetworkImage(
                                  imageUrl: _series.posterUrl!,
                                  fit: BoxFit.cover,
                                  memCacheWidth: PlatformCapabilities.isAndroid
                                      ? 180
                                      : 280,
                                  fadeInDuration: PlatformCapabilities.isAndroid
                                      ? Duration.zero
                                      : const Duration(milliseconds: 140),
                                  fadeOutDuration: Duration.zero,
                                  errorWidget: (_, _, _) =>
                                      _seriesPlaceholder(),
                                )
                              : _seriesPlaceholder(),
                        ),
                      ),
                      SizedBox(width: compactLayout ? 12 : 20),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _series.seriesName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: AppFonts.display,
                                      fontSize: compactLayout ? 22 : 30,
                                      fontWeight: FontWeight.w700,
                                      height: 1.05,
                                      color: AppColors.ink,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: _series.isFavorite
                                      ? 'Quitar de favoritos'
                                      : 'Añadir a favoritos',
                                  visualDensity: compactLayout
                                      ? VisualDensity.compact
                                      : VisualDensity.standard,
                                  padding: compactLayout
                                      ? EdgeInsets.zero
                                      : null,
                                  constraints: compactLayout
                                      ? const BoxConstraints(
                                          minWidth: 32,
                                          minHeight: 32,
                                        )
                                      : null,
                                  icon: Icon(
                                    _series.isFavorite
                                        ? Icons.favorite_rounded
                                        : Icons.favorite_border_rounded,
                                    size: compactLayout ? 17 : 19,
                                    color: _series.isFavorite
                                        ? AppColors.onAirRed
                                        : AppColors.inkSecondary,
                                  ),
                                  onPressed: () async {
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
                                IconButton(
                                  visualDensity: compactLayout
                                      ? VisualDensity.compact
                                      : VisualDensity.standard,
                                  padding: compactLayout
                                      ? EdgeInsets.zero
                                      : null,
                                  constraints: compactLayout
                                      ? const BoxConstraints(
                                          minWidth: 32,
                                          minHeight: 32,
                                        )
                                      : null,
                                  icon: Icon(
                                    Icons.close_rounded,
                                    size: compactLayout ? 18 : 20,
                                  ),
                                  color: AppColors.inkSecondary,
                                  onPressed: () => Navigator.of(context).pop(),
                                ),
                              ],
                            ),
                            SizedBox(height: compactLayout ? 2 : 6),
                            Wrap(
                              spacing: compactLayout ? 10 : 14,
                              runSpacing: 3,
                              children: metaItems
                                  .map(
                                    (m) => Text(
                                      m,
                                      style: TextStyle(
                                        fontSize: compactLayout ? 11.5 : 12.5,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                        color: AppColors.inkSecondary,
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                            SizedBox(height: compactLayout ? 6 : 10),
                            MultiSourceRatingBreakdown(
                              compositeRating: _series.rating,
                              imdbRating: _series.imdbRating,
                              letterboxdRating5: _series.letterboxdRating,
                              tmdbRating: _series.tmdbRating,
                              voteCount: _series.voteCount,
                              loading: !_series.metadataFetched,
                            ),
                            SizedBox(height: compactLayout ? 6 : 10),
                            Text(
                              (_series.plot != null &&
                                      _series.plot!.trim().isNotEmpty)
                                  ? _series.plot!.trim()
                                  : 'Elige una temporada y un episodio para reproducir.',
                              maxLines: compactLayout ? 2 : 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: compactLayout ? 12 : 13,
                                height: 1.35,
                                color: AppColors.inkSecondary,
                              ),
                            ),
                            if (!compactLayout &&
                                (_series.directorList.isNotEmpty ||
                                    _series.castList.isNotEmpty)) ...[
                              const SizedBox(height: 10),
                              _CreditsSection(
                                directors: _series.directorList,
                                cast: _series.castList,
                                compact: true,
                                onSelectPerson: (name) {
                                  Navigator.of(context).pop();
                                  ctrl.openSeriesExplorer(person: name);
                                },
                              ),
                            ],
                            if (primaryEpisode != null &&
                                primaryPlayLabel != null) ...[
                              SizedBox(height: compactLayout ? 8 : 12),
                              TvFocusable(
                                focusNode: _primaryPlayFocusNode,
                                ensureVisibleOnFocus: false,
                                onTap: () {
                                  Navigator.of(context).pop();
                                  ctrl.playVod(
                                    primaryEpisode,
                                    seriesEpisodes: _episodes,
                                  );
                                },
                                builder: (context, highlighted, focused) =>
                                    AnimatedContainer(
                                  duration: const Duration(milliseconds: 110),
                                  padding: EdgeInsets.symmetric(
                                    horizontal: compactLayout ? 13 : 16,
                                    vertical: compactLayout ? 7 : 9,
                                  ),
                                  decoration: BoxDecoration(
                                    color:
                                        focused ? Colors.white : AppColors.ink,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: focused
                                          ? AppColors.focusRing
                                          : Colors.transparent,
                                      width: 2.0,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.play_arrow_rounded,
                                        size: compactLayout ? 16 : 18,
                                        color: AppColors.canvas,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        primaryPlayLabel,
                                        style: TextStyle(
                                          fontSize:
                                              compactLayout ? 12.5 : 13,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.canvas,
                                        ),
                                      ),
                                    ],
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
              ),

              // Underline Season Tabs (zero boxes!)
              if (seasons.isNotEmpty)
                Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  alignment: Alignment.centerLeft,
                  decoration: const BoxDecoration(
                    color: AppColors.canvas,
                    border: Border(
                      bottom: BorderSide(color: AppColors.hairline),
                    ),
                  ),
                  child: FocusTraversalGroup(
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                      itemCount: seasons.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (_, idx) {
                        final s = seasons[idx];
                        final active = s == _selectedSeason;
                        final tabEpisodes = _episodes
                            .where((e) => (e.seasonNumber ?? 1) == s)
                            .toList();
                        final seasonFullyWatched = tabEpisodes.isNotEmpty &&
                            tabEpisodes.every((e) => e.isWatched);
                        return TvFocusable(
                          onTap: () => setState(() => _selectedSeason = s),
                          onLongPress: () =>
                              _showSeasonWatchedMenu(s, tabEpisodes),
                          onSecondaryTap: () =>
                              _showSeasonWatchedMenu(s, tabEpisodes),
                          builder: (context, highlighted, focused) => Stack(
                            alignment: Alignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: focused
                                      ? AppColors.surfaceLift
                                      : (highlighted
                                          ? AppColors.ink.withValues(alpha: 0.05)
                                          : Colors.transparent),
                                  borderRadius: BorderRadius.circular(6),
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
                                    Text(
                                      'Temporada $s',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: (focused || active)
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                        color:
                                            (focused || active || highlighted)
                                                ? AppColors.ink
                                                : AppColors.inkMuted,
                                      ),
                                    ),
                                    if (seasonFullyWatched) ...[
                                      const SizedBox(width: 5),
                                      const Icon(
                                        Icons.check_circle_rounded,
                                        size: 13,
                                        color: AppColors.playingGreen,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (active)
                                Positioned(
                                  left: 12,
                                  right: 12,
                                  bottom: 0,
                                  child: Container(
                                    height: 2,
                                    color: AppColors.ink,
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),

              // Flat Hairline Episode Rows (zero cards, zero boxed episode codes)
              Expanded(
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
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          scrollCacheExtent:
                              const ScrollCacheExtent.pixels(600),
                          itemCount: seasonEpisodes.length,
                          separatorBuilder: (_, _) => const Divider(
                            height: 1,
                            indent: 12,
                            endIndent: 12,
                            color: AppColors.hairline,
                          ),
                          itemBuilder: (context, idx) {
                            final ep = seasonEpisodes[idx];
                            return TvFocusable(
                              focusNode:
                                  idx == 0 ? _firstEpisodeFocusNode : null,
                              onTap: () {
                                Navigator.of(context).pop();
                                ctrl.playVod(ep, seriesEpisodes: _episodes);
                              },
                              onLongPress: () => _showEpisodeWatchedMenu(ep),
                              onSecondaryTap: () => _showEpisodeWatchedMenu(ep),
                              builder: (context, highlighted, focused) =>
                                  Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: focused
                                      ? AppColors.surfaceLift
                                      : (highlighted
                                          ? AppColors.ink.withValues(alpha: 0.04)
                                          : Colors.transparent),
                                  borderRadius: BorderRadius.circular(7),
                                  border: Border.all(
                                    color: focused
                                        ? AppColors.focusRing
                                        : Colors.transparent,
                                    width: 1.5,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 58,
                                      child: Text(
                                        ep.episodeCode,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                          color: focused
                                              ? AppColors.signalAmber
                                              : AppColors.inkMuted,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            ep.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: focused
                                                  ? FontWeight.w600
                                                  : FontWeight.w500,
                                              color: AppColors.ink,
                                            ),
                                          ),
                                          if (ep.watchProgress > 0) ...[
                                            const SizedBox(height: 6),
                                            SizedBox(
                                              width: 160,
                                              child: ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(2),
                                                child: LinearProgressIndicator(
                                                  value: ep.watchProgress,
                                                  minHeight: 2.5,
                                                  backgroundColor:
                                                      AppColors.hairline,
                                                  valueColor:
                                                      const AlwaysStoppedAnimation<
                                                          Color>(
                                                    AppColors.signalAmber,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    if (ep.isWatched) ...[
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.playingGreen
                                              .withValues(alpha: 0.14),
                                          borderRadius:
                                              BorderRadius.circular(5),
                                          border: Border.all(
                                            color: AppColors.playingGreen
                                                .withValues(alpha: 0.42),
                                          ),
                                        ),
                                        child: const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.check_circle_rounded,
                                              size: 13,
                                              color: AppColors.playingGreen,
                                            ),
                                            SizedBox(width: 4),
                                            Text(
                                              'Visto',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.playingGreen,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                    Icon(
                                      Icons.play_arrow_rounded,
                                      color: (focused || highlighted)
                                          ? AppColors.ink
                                          : AppColors.inkMuted,
                                      size: 21,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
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
                  fontSize: 13.5,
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
                        borderRadius: BorderRadius.circular(8),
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
                        borderRadius: BorderRadius.circular(8),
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

  Widget _seriesPlaceholder() => Container(
        color: AppColors.surfaceElevated,
        child: const Icon(
          Icons.live_tv_rounded,
          size: 32,
          color: AppColors.inkMuted,
        ),
      );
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
            borderRadius: BorderRadius.circular(12),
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
                    fontSize: 18,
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
                      fontSize: 12.5,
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
                        borderRadius: BorderRadius.circular(8),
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
                                fontSize: 13.5,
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
                      borderRadius: BorderRadius.circular(8),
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

/// Unboxed clickable credits block (Dirección & Reparto) — zero pill boxes.
class _CreditsSection extends StatelessWidget {
  final List<String> directors;
  final List<String> cast;
  final bool compact;
  final ValueChanged<String> onSelectPerson;

  const _CreditsSection({
    required this.directors,
    required this.cast,
    this.compact = false,
    required this.onSelectPerson,
  });

  @override
  Widget build(BuildContext context) {
    final visibleCast = cast.take(compact ? 6 : 10).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (directors.isNotEmpty) ...[
          _CreditRow(
            label: 'Dirección',
            names: directors.take(3).toList(),
            onSelect: onSelectPerson,
          ),
          if (visibleCast.isNotEmpty) SizedBox(height: compact ? 5 : 7),
        ],
        if (visibleCast.isNotEmpty)
          _CreditRow(
            label: 'Reparto',
            names: visibleCast,
            onSelect: onSelectPerson,
          ),
      ],
    );
  }
}

class _CreditRow extends StatelessWidget {
  final String label;
  final List<String> names;
  final ValueChanged<String> onSelect;

  const _CreditRow({
    required this.label,
    required this.names,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: AppColors.inkMuted,
          ),
        ),
        for (var i = 0; i < names.length; i++)
          _PersonTextLink(
            name: names[i],
            showComma: i < names.length - 1,
            onTap: () => onSelect(names[i]),
          ),
      ],
    );
  }
}

class _PersonTextLink extends StatelessWidget {
  final String name;
  final bool showComma;
  final VoidCallback onTap;

  const _PersonTextLink({
    required this.name,
    required this.showComma,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      onTap: onTap,
      builder: (context, highlighted, focused) => Container(
        padding: focused
            ? const EdgeInsets.symmetric(horizontal: 5, vertical: 1)
            : EdgeInsets.zero,
        decoration: focused
            ? BoxDecoration(
                color: AppColors.surfaceLift,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: AppColors.focusRing, width: 1.2),
              )
            : null,
        child: Text(
          showComma ? '$name,' : name,
          style: TextStyle(
            fontSize: 12.2,
            fontWeight: (highlighted || focused)
                ? FontWeight.w600
                : FontWeight.w500,
            color: (highlighted || focused)
                ? AppColors.ink
                : AppColors.ink.withValues(alpha: 0.84),
            decoration: (highlighted && !focused)
                ? TextDecoration.underline
                : TextDecoration.none,
            decorationColor: AppColors.inkSecondary,
          ),
        ),
      ),
    );
  }
}
