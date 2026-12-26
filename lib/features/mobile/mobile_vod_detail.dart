import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/app_log.dart';
import '../../data/models/stremio_addon.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/person_photo_resolver.dart';
import '../../player/iptv_player_controller.dart';
import '../addons/stremio_streams_dialog.dart';
import '../vod/vod_ambient_color.dart';
import '../vod/vod_detail_logic.dart';
import '../vod/widgets/vod_detail_dialogs.dart';
import '../vod/widgets/vod_detail_widgets.dart';
import '../vod/widgets/vod_poster_card.dart';
import 'mobile_theme.dart';

/// Full-bleed cinematic movie detail page for Android phones.
class MobileMovieDetailSheet extends ConsumerStatefulWidget {
  final VodItem movie;
  final Future<void> Function(VodItem movie, {bool resume}) onPlay;
  final ValueChanged<String>? onSelectPerson;
  final ValueChanged<VodItem>? onOpenSimilar;

  const MobileMovieDetailSheet({
    super.key,
    required this.movie,
    required this.onPlay,
    this.onSelectPerson,
    this.onOpenSimilar,
  });

  static Future<void> show(
    BuildContext context, {
    required VodItem movie,
    required Future<void> Function(VodItem movie, {bool resume}) onPlay,
    ValueChanged<String>? onSelectPerson,
    ValueChanged<VodItem>? onOpenSimilar,
  }) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Cerrar',
      barrierColor: MobileColors.canvas,
      pageBuilder: (_, _, _) => MobileMovieDetailSheet(
        movie: movie,
        onPlay: onPlay,
        onSelectPerson: onSelectPerson,
        onOpenSimilar: onOpenSimilar,
      ),
    );
  }

  @override
  ConsumerState<MobileMovieDetailSheet> createState() =>
      _MobileMovieDetailSheetState();
}

class _MobileMovieDetailSheetState
    extends ConsumerState<MobileMovieDetailSheet> {
  late VodItem _movie;
  List<VodItem> _similar = const [];
  Color _ambientColor = VodDetailPalette.mobile.canvas;
  String? _ambientArtUrl;
  VodAmbientColorSubscription _ambientSub = VodAmbientColorSubscription.noop;

  @override
  void initState() {
    super.initState();
    _movie = widget.movie;
    _syncAmbientColor();
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    _ambientSub.dispose();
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
    final fallback = VodDetailPalette.mobile.canvas;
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

  Future<void> _bootstrap() async {
    try {
      final enriched = await ref
          .read(kromaControllerProvider.notifier)
          .enrichMovieIfNeeded(_movie);
      if (mounted) {
        setState(() => _movie = enriched);
        _syncAmbientColor();
      }
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/mobile/mobile_vod_detail.dart: movie enrich',
        e,
        st,
      );
    }
    try {
      final repo = ref.read(iptvRepositoryProvider);
      final genre =
          _movie.canonicalGenre != 'Otros' ? _movie.canonicalGenre : null;
      final list = await repo.queryUnifiedMovies(
        playlistId: _movie.playlistId,
        genre: genre,
        limit: 16,
      );
      if (mounted) {
        setState(() {
          _similar = VodDetailLogic.similarMovies(list, current: _movie);
        });
      }
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/mobile/mobile_vod_detail.dart: similar movies',
        e,
        st,
      );
    }
  }

  Future<void> _openSources() async {
    if (!VodDetailLogic.isValidImdbId(_movie.imdbId)) return;
    final movie = _movie;
    await showDialog<void>(
      context: context,
      builder: (_) => StremioStreamsDialog(
        movie: CinemetaMovie(
          imdbId: movie.imdbId!.trim(),
          name: movie.cleanTitle,
          year: movie.year,
          posterUrl: movie.posterUrl,
          description: movie.plot,
          imdbRating: movie.imdbRating ?? movie.rating,
        ),
        onPlay: (source) async {
          Navigator.of(context).pop();
          await ref.read(kromaControllerProvider.notifier).playExternalStream(
                title: movie.cleanTitle,
                url: source.url,
                headers: source.headers,
                imdbId: movie.imdbId,
                year: movie.year,
                posterUrl: movie.posterUrl,
                description: movie.plot,
                imdbRating: movie.imdbRating ?? movie.rating,
              );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const palette = VodDetailPalette.mobile;
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final topInset = padding.top;
    final bottomInset = padding.bottom;
    final heroH = (size.height * 0.54).clamp(320.0, 520.0);
    final art = _currentArtUrl();
    final genresLine = VodDetailLogic.movieGenresLine(_movie);
    final hasRatings = _movie.rating != null ||
        _movie.imdbRating != null ||
        _movie.letterboxdRating != null ||
        _movie.tmdbRating != null ||
        !_movie.metadataFetched;

    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: _ambientColor),
      duration: AppMotion.duration(
        context,
        const Duration(milliseconds: 360),
      ),
      builder: (context, animatedBg, _) {
        final bg = animatedBg ?? palette.canvas;
        return Material(
          color: bg,
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: SizedBox(
                  height: heroH,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      VodDetailArtwork(
                        imageUrl: art,
                        fallbackTitle: _movie.cleanTitle,
                        palette: palette,
                      ),
                      VodDetailHeroScrim(
                        palette: palette,
                        ambientColor: bg,
                      ),
                      Positioned(
                        top: topInset + 8,
                        left: 14,
                        child: VodDetailBackButton(
                          palette: palette,
                          ambientColor: bg,
                          onBack: () => Navigator.of(context).maybePop(),
                        ),
                      ),
                      Positioned(
                        left: 20,
                        right: 20,
                        bottom: 16,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            VodDetailTitleMark(
                              title: _movie.cleanTitle,
                              logoUrl:
                                  VodDetailLogic.titleLogoUrl(_movie.imdbId),
                              palette: palette,
                              logoHeight: 56,
                              titleSize: 28,
                              alignment: Alignment.center,
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 8),
                            VodDetailMetaRow(
                              items: VodDetailLogic.movieMetaItems(_movie),
                              palette: palette,
                              alignment: WrapAlignment.center,
                            ),
                            if (genresLine != null) ...[
                              const SizedBox(height: 4),
                              VodDetailGenresLine(
                                genres: genresLine,
                                palette: palette,
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      VodDetailActionButton(
                        label: VodDetailLogic.moviePrimaryCta(_movie),
                        icon: Icons.play_arrow_rounded,
                        palette: palette,
                        primary: true,
                        ambientColor: bg,
                        onTap: () {
                          Navigator.pop(context);
                          widget.onPlay(_movie, resume: _movie.hasResume);
                        },
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (_movie.hasResume)
                            VodDetailActionButton(
                              label: 'Empezar de cero',
                              icon: Icons.replay_rounded,
                              palette: palette,
                              ambientColor: bg,
                              onTap: () {
                                Navigator.pop(context);
                                widget.onPlay(_movie, resume: false);
                              },
                            ),
                          VodDetailActionButton(
                            label: _movie.isFavorite
                                ? 'En favoritos'
                                : 'Favorito',
                            icon: _movie.isFavorite
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            palette: palette,
                            active: _movie.isFavorite,
                            activeColor: palette.accent,
                            ambientColor: bg,
                            onTap: () async {
                              await ctrl.toggleVodFavorite(_movie);
                              if (mounted) {
                                setState(() {
                                  _movie = _movie.copyWith(
                                    isFavorite: !_movie.isFavorite,
                                  );
                                });
                              }
                            },
                          ),
                          VodDetailActionButton(
                            label: _movie.isWatched ? 'Visto' : 'Marcar visto',
                            icon: _movie.isWatched
                                ? Icons.check_circle_rounded
                                : Icons.check_circle_outline_rounded,
                            palette: palette,
                            active: _movie.isWatched,
                            activeColor: palette.playingGreen,
                            ambientColor: bg,
                            onTap: () async {
                              final updated =
                                  await ctrl.toggleVodWatched(_movie);
                              if (mounted) setState(() => _movie = updated);
                            },
                          ),
                          if (VodDetailLogic.isValidImdbId(_movie.imdbId))
                            VodDetailActionButton(
                              label: 'Fuentes',
                              icon: Icons.extension_rounded,
                              palette: palette,
                              ambientColor: bg,
                              onTap: _openSources,
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: VodExpandableSynopsis(
                          text: _movie.plot ?? '',
                          palette: palette,
                        ),
                      ),
                      if (hasRatings) ...[
                        const SizedBox(height: 14),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: MultiSourceRatingBreakdown(
                            compositeRating: _movie.rating,
                            imdbRating: _movie.imdbRating,
                            letterboxdRating5: _movie.letterboxdRating,
                            tmdbRating: _movie.tmdbRating,
                            voteCount: _movie.voteCount,
                            loading: !_movie.metadataFetched,
                            compact: true,
                          ),
                        ),
                      ],
                    ],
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
                    if (widget.onSelectPerson != null) {
                      widget.onSelectPerson!(name);
                    } else {
                      ctrl.openMovieExplorer(person: name);
                    }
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
                      palette: palette,
                      onTap: () {
                        if (widget.onOpenSimilar != null) {
                          widget.onOpenSimilar!(item);
                          return;
                        }
                        Navigator.of(context).pushReplacement(
                          PageRouteBuilder<void>(
                            opaque: true,
                            pageBuilder: (_, _, _) => MobileMovieDetailSheet(
                              movie: item,
                              onPlay: widget.onPlay,
                              onSelectPerson: widget.onSelectPerson,
                              onOpenSimilar: widget.onOpenSimilar,
                            ),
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
              if (bottomInset > 0)
                SliverToBoxAdapter(child: SizedBox(height: bottomInset)),
            ],
          ),
        );
      },
    );
  }
}

/// Full-bleed cinematic series detail page for Android phones.
class MobileSeriesDetailSheet extends ConsumerStatefulWidget {
  final SeriesSummary series;
  final Future<void> Function(VodItem episode, List<VodItem> allEpisodes)
      onPlayEpisode;
  final ValueChanged<String>? onSelectPerson;
  final ValueChanged<SeriesSummary>? onOpenSimilar;

  const MobileSeriesDetailSheet({
    super.key,
    required this.series,
    required this.onPlayEpisode,
    this.onSelectPerson,
    this.onOpenSimilar,
  });

  static Future<void> show(
    BuildContext context, {
    required SeriesSummary series,
    required Future<void> Function(VodItem episode, List<VodItem> allEpisodes)
        onPlayEpisode,
    ValueChanged<String>? onSelectPerson,
    ValueChanged<SeriesSummary>? onOpenSimilar,
  }) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Cerrar',
      barrierColor: MobileColors.canvas,
      pageBuilder: (_, _, _) => MobileSeriesDetailSheet(
        series: series,
        onPlayEpisode: onPlayEpisode,
        onSelectPerson: onSelectPerson,
        onOpenSimilar: onOpenSimilar,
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
  List<SeriesSummary> _similar = const [];
  int _selectedSeason = 1;
  bool _antiSpoiler = false;
  final ScrollController _episodeScroll = ScrollController();
  Color _ambientColor = VodDetailPalette.mobile.canvas;
  String? _ambientArtUrl;
  VodAmbientColorSubscription _ambientSub = VodAmbientColorSubscription.noop;

  @override
  void initState() {
    super.initState();
    _series = widget.series;
    _syncAmbientColor();
    unawaited(_load());
  }

  @override
  void dispose() {
    _ambientSub.dispose();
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
    final fallback = VodDetailPalette.mobile.canvas;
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

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loadingEpisodes = true;
        _episodesError = null;
      });
    }
    unawaited(() async {
      final pref = await loadVodAntiSpoilerPref();
      if (mounted) setState(() => _antiSpoiler = pref);
    }());
    unawaited(PersonPhotoResolver.instance.prefetchSeriesCast(_series.seriesName));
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

    SeriesSummary enriched = _series;
    try {
      enriched = await enrichedFuture;
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/mobile/mobile_vod_detail.dart: series enrich',
        e,
        st,
      );
    }
    if (!mounted) return;

    final ordered = VodSeriesProgressHelper.sortEpisodes(eps);
    final seasons = VodDetailLogic.seasonsOf(ordered);
    final primary = VodSeriesProgressHelper.resolveSeriesPrimaryPlayEpisode(
      ordered,
      alreadySorted: true,
    );
    final defaultSeason = primary?.effectiveSeasonNumber ??
        (seasons.isNotEmpty ? seasons.first : 1);

    setState(() {
      _series = enriched;
      _episodes = ordered;
      _episodesError = errorMessage;
      _selectedSeason = defaultSeason;
      _loadingEpisodes = false;
    });
    _syncAmbientColor();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_episodeScroll.hasClients) return;
      final seasonEps = VodDetailLogic.episodesForSeason(
        _episodes,
        defaultSeason,
        alreadySorted: true,
      );
      final index = VodDetailLogic.indexOfEpisode(seasonEps, primary);
      _episodeScroll.jumpTo(
        (index * 234.0).clamp(0.0, _episodeScroll.position.maxScrollExtent),
      );
    });

    try {
      final genre =
          _series.canonicalGenre != 'Otros' ? _series.canonicalGenre : null;
      final similar = await repo.queryUnifiedSeries(
        playlistId: _series.playlistId,
        genre: genre,
        limit: 16,
      );
      if (mounted) {
        setState(() {
          _similar = VodDetailLogic.similarSeries(similar, current: _series);
        });
      }
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/mobile/mobile_vod_detail.dart: similar series',
        e,
        st,
      );
    }
  }

  Future<void> _applyWatched(List<VodItem> targets, bool watched) async {
    if (targets.isEmpty) return;
    final updated = await ref.read(kromaControllerProvider.notifier).setEpisodesWatched(
          targets,
          watched: watched,
          seriesName: _series.seriesName,
          playlistId: _series.playlistId,
          allSeriesEpisodes: _episodes,
        );
    if (mounted) setState(() => _episodes = updated);
  }

  @override
  Widget build(BuildContext context) {
    const palette = VodDetailPalette.mobile;
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final seasons = VodDetailLogic.seasonsOf(_episodes);
    final seasonEpisodes = VodDetailLogic.episodesForSeason(
      _episodes,
      _selectedSeason,
      alreadySorted: true,
    );
    final primary = VodSeriesProgressHelper.resolveSeriesPrimaryPlayEpisode(
      _episodes,
      alreadySorted: true,
    );
    final hasProgress = VodDetailLogic.seriesHasWatchProgress(_episodes);
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final topInset = padding.top;
    final bottomInset = padding.bottom;
    final heroH = (size.height * 0.44).clamp(270.0, 440.0);
    final art = _currentArtUrl();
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
        return Material(
          color: bg,
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: SizedBox(
                  height: heroH,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      VodDetailArtwork(
                        imageUrl: art,
                        fallbackTitle: _series.seriesName,
                        palette: palette,
                        fallbackIcon: Icons.live_tv_rounded,
                      ),
                      VodDetailHeroScrim(
                        palette: palette,
                        ambientColor: bg,
                      ),
                      Positioned(
                        top: topInset + 8,
                        left: 14,
                        child: VodDetailBackButton(
                          palette: palette,
                          ambientColor: bg,
                          onBack: () => Navigator.of(context).maybePop(),
                        ),
                      ),
                      Positioned(
                        left: 20,
                        right: 20,
                        bottom: 14,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            VodDetailTitleMark(
                              title: _series.seriesName,
                              logoUrl:
                                  VodDetailLogic.titleLogoUrl(_series.imdbId),
                              palette: palette,
                              logoHeight: 52,
                              titleSize: 28,
                              alignment: Alignment.center,
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 8),
                            VodDetailMetaRow(
                              items: VodDetailLogic.seriesMetaItems(
                                _series,
                                seasonCount: seasons.isNotEmpty
                                    ? seasons.length
                                    : _series.seasonCount,
                                episodeCount: _episodes.isNotEmpty
                                    ? _episodes.length
                                    : _series.episodeCount,
                              ),
                              palette: palette,
                              alignment: WrapAlignment.center,
                            ),
                            if (genresLine != null) ...[
                              const SizedBox(height: 4),
                              VodDetailGenresLine(
                                genres: genresLine,
                                palette: palette,
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (primary != null) ...[
                        VodDetailActionButton(
                          label: VodDetailLogic.seriesPrimaryCta(
                            primary,
                            hasWatchProgress: hasProgress,
                          ),
                          icon: Icons.play_arrow_rounded,
                          palette: palette,
                          primary: true,
                          ambientColor: bg,
                          onTap: () {
                            Navigator.pop(context);
                            widget.onPlayEpisode(primary, _episodes);
                          },
                        ),
                        const SizedBox(height: 10),
                      ],
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (primary != null && primary.hasResume)
                            VodDetailActionButton(
                              label: 'Empezar de cero',
                              icon: Icons.replay_rounded,
                              palette: palette,
                              ambientColor: bg,
                              onTap: () {
                                Navigator.pop(context);
                                widget.onPlayEpisode(
                                  primary.copyWith(resumePositionSec: 0),
                                  _episodes,
                                );
                              },
                            ),
                          VodDetailActionButton(
                            label: _series.isFavorite
                                ? 'En favoritos'
                                : 'Favorito',
                            icon: _series.isFavorite
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            palette: palette,
                            active: _series.isFavorite,
                            activeColor: palette.accent,
                            ambientColor: bg,
                            onTap: () async {
                              await ctrl.toggleSeriesFavorite(_series);
                              if (mounted) {
                                setState(() {
                                  _series = _series.copyWith(
                                    isFavorite: !_series.isFavorite,
                                  );
                                });
                              }
                            },
                          ),
                          if (seasonEpisodes.isNotEmpty)
                            VodDetailActionButton(
                              label: seasonFullyWatched
                                  ? 'Temporada vista'
                                  : 'Marcar temporada',
                              icon: Icons.done_all_rounded,
                              palette: palette,
                              active: seasonFullyWatched,
                              activeColor: palette.playingGreen,
                              ambientColor: bg,
                              onTap: () => _applyWatched(
                                seasonEpisodes,
                                !seasonFullyWatched,
                              ),
                            ),
                          VodDetailActionButton(
                            label: _antiSpoiler
                                ? 'Anti-spoiler'
                                : 'Anti-spoiler off',
                            icon: _antiSpoiler
                                ? Icons.visibility_off_rounded
                                : Icons.visibility_rounded,
                            palette: palette,
                            active: _antiSpoiler,
                            ambientColor: bg,
                            onTap: () async {
                              final next = !_antiSpoiler;
                              setState(() => _antiSpoiler = next);
                              await saveVodAntiSpoilerPref(next);
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: VodExpandableSynopsis(
                          text: _series.plot ?? '',
                          palette: palette,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (seasons.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: VodSeasonTabs(
                      seasons: seasons,
                      selectedSeason: _selectedSeason,
                      episodes: _episodes,
                      palette: palette,
                      onSelectSeason: (s) =>
                          setState(() => _selectedSeason = s),
                    ),
                  ),
                ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 152,
                  child: _loadingEpisodes
                      ? const Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: MobileColors.accent,
                          ),
                        )
                      : (_episodesError != null || seasonEpisodes.isEmpty)
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _episodesError ??
                                          'No se encontraron episodios para esta serie.',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontFamily: 'IBMPlexSans',
                                        fontSize: 13,
                                        color: MobileColors.inkSecondary,
                                      ),
                                    ),
                                    if (_episodesError != null) ...[
                                      const SizedBox(height: 12),
                                      TextButton.icon(
                                        onPressed: () => unawaited(_load()),
                                        icon: const Icon(
                                          Icons.refresh_rounded,
                                          size: 16,
                                        ),
                                        label: const Text('Reintentar'),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            )
                          : ListView.separated(
                              key: const ValueKey(
                                'mobile_series_episodes_list',
                              ),
                              controller: _episodeScroll,
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                              itemCount: seasonEpisodes.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 10),
                              itemBuilder: (_, idx) {
                                final ep = seasonEpisodes[idx];
                                return VodEpisodeCard(
                                  episode: ep,
                                  palette: palette,
                                  antiSpoiler: _antiSpoiler,
                                  onPlay: () {
                                    Navigator.pop(context);
                                    widget.onPlayEpisode(ep, _episodes);
                                  },
                                  onToggleWatched: () =>
                                      _applyWatched([ep], !ep.isWatched),
                                );
                              },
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
                    if (widget.onSelectPerson != null) {
                      widget.onSelectPerson!(name);
                    } else {
                      ctrl.openSeriesExplorer(person: name);
                    }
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
                      palette: palette,
                      onTap: () {
                        if (widget.onOpenSimilar != null) {
                          widget.onOpenSimilar!(item);
                          return;
                        }
                        Navigator.of(context).pushReplacement(
                          PageRouteBuilder<void>(
                            opaque: true,
                            pageBuilder: (_, _, _) => MobileSeriesDetailSheet(
                              series: item,
                              onPlayEpisode: widget.onPlayEpisode,
                              onSelectPerson: widget.onSelectPerson,
                              onOpenSimilar: widget.onOpenSimilar,
                            ),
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
                    streamUrl: primary?.streamUrl ?? '',
                    platform: _series.platform,
                    imdbId: _series.imdbId,
                  ),
                  palette: palette,
                ),
              ),
              if (bottomInset > 0)
                SliverToBoxAdapter(child: SizedBox(height: bottomInset)),
            ],
          ),
        );
      },
    );
  }
}
