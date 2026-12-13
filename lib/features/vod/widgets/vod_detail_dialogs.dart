import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/channel_name_normalizer.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/vod_item.dart';
import '../../../player/iptv_player_controller.dart';
import 'vod_poster_card.dart';

/// Rich Cinema Detail Modal for Movies (backdrop, IMDb rating, synopsis, resume/play).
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
    if (!_movie.metadataFetched || _movie.plot == null || _movie.plot!.isEmpty) {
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
    final modalW = (screen.width - 40).clamp(320.0, 760.0);
    final modalMaxH = (screen.height - 32).clamp(320.0, 560.0);

    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: modalW,
          constraints: BoxConstraints(maxHeight: modalMaxH),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppColors.bgSurface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.borderStrong),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.75),
                blurRadius: 36,
              ),
            ],
          ),
          child: Stack(
            children: [
              // Subtle blurred backdrop image at top
              if (_movie.backdropUrl != null &&
                  _movie.backdropUrl!.startsWith('http'))
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: 240,
                  child: Opacity(
                    opacity: 0.35,
                    child: CachedNetworkImage(
                      imageUrl: _movie.backdropUrl!,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.0, 0.42, 1.0],
                      colors: [
                        AppColors.bgSurface.withValues(alpha: 0.45),
                        AppColors.bgSurface.withValues(alpha: 0.96),
                        AppColors.bgSurface,
                      ],
                    ),
                  ),
                ),
              ),

              Padding(
                padding: const EdgeInsets.all(24),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Poster
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        width: 210,
                        height: 315,
                        child: (_movie.posterUrl != null &&
                                _movie.posterUrl!.startsWith('http'))
                            ? CachedNetworkImage(
                                imageUrl: _movie.posterUrl!,
                                fit: BoxFit.cover,
                                errorWidget: (_, _, _) => Container(
                                  color: AppColors.bgElevated,
                                  child: const Icon(
                                    Icons.movie_rounded,
                                    size: 48,
                                    color: AppColors.textMuted,
                                  ),
                                ),
                              )
                            : Container(
                                color: AppColors.bgElevated,
                                child: const Icon(
                                  Icons.movie_rounded,
                                  size: 48,
                                  color: AppColors.textMuted,
                                ),
                              ),
                      ),
                    ),

                    const SizedBox(width: 22),

                    // Details + Actions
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
                                    fontSize: 23,
                                    fontWeight: FontWeight.w800,
                                    height: 1.15,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () => Navigator.of(context).pop(),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),

                          // Multi-source Ratings (Average + IMDb + Letterboxd + TMDB)
                          MultiSourceRatingBreakdown(
                            compositeRating: _movie.rating,
                            imdbRating: _movie.imdbRating,
                            letterboxdRating5: _movie.letterboxdRating,
                            tmdbRating: _movie.tmdbRating,
                            voteCount: _movie.voteCount,
                            loading: !_movie.metadataFetched,
                          ),
                          const SizedBox(height: 10),

                          // Platform + Genre + Year + Runtime + Quality
                          Wrap(
                            spacing: 7,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (_movie.platform != 'Otros')
                                _InfoChip(_movie.platform, cyan: true),
                              if (_movie.canonicalGenre != 'Otros')
                                _InfoChip(_movie.canonicalGenre),
                              if (_movie.year != null)
                                _InfoChip('${_movie.year}'),
                              if (_movie.runtime != null &&
                                  _movie.runtime!.isNotEmpty)
                                _InfoChip(_movie.runtime!),
                              if (badge != null) _InfoChip(badge, cyan: true),
                            ],
                          ),

                          if (_movie.genres != null &&
                              _movie.genres!.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              _movie.genres!,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.accentCyan,
                              ),
                            ),
                          ],

                          const SizedBox(height: 14),

                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 165),
                            child: SingleChildScrollView(
                              child: Text(
                                (_movie.plot != null &&
                                        _movie.plot!.trim().isNotEmpty)
                                    ? _movie.plot!.trim()
                                    : 'Sin sinopsis disponible. Pulsa Reproducir para verla con mejora de imagen GPU automática.',
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  height: 1.48,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          ),

                          const SizedBox(height: 20),

                          // Action Buttons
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
                                style: ButtonStyle(
                                  backgroundColor: WidgetStateProperty.all(
                                    Colors.white,
                                  ),
                                  foregroundColor: WidgetStateProperty.all(
                                    const Color(0xFF090C12),
                                  ),
                                  side: WidgetStateProperty.resolveWith(
                                    (states) =>
                                        states.contains(WidgetState.focused)
                                            ? const BorderSide(
                                                color: AppColors.accentCyan,
                                                width: 2.2,
                                              )
                                            : BorderSide.none,
                                  ),
                                  shape: WidgetStateProperty.all(
                                    RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(24),
                                    ),
                                  ),
                                  padding: WidgetStateProperty.all(
                                    const EdgeInsets.symmetric(
                                      horizontal: 22,
                                      vertical: 13,
                                    ),
                                  ),
                                ),
                                icon: const Icon(Icons.play_arrow_rounded),
                                label: Text(
                                  _movie.hasResume
                                      ? 'Continuar (${_fmtSec(_movie.resumePositionSec)})'
                                      : 'Reproducir',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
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
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 13,
                                    ),
                                  ),
                                  icon: const Icon(Icons.replay_rounded, size: 18),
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
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 13,
                                  ),
                                ),
                                icon: Icon(
                                  _movie.isFavorite
                                      ? Icons.favorite_rounded
                                      : Icons.favorite_border_rounded,
                                  size: 18,
                                  color: _movie.isFavorite
                                      ? AppColors.accentLive
                                      : AppColors.textSecondary,
                                ),
                                label: Text(
                                  _movie.isFavorite ? 'Favorita' : 'Favorito',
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

  String _fmtSec(int sec) {
    final d = Duration(seconds: sec);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}

/// Rich Series Detail Modal with IMDb rating, Season tabs, and Episode list.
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
  final FocusNode _firstEpisodeFocusNode =
      FocusNode(debugLabel: 'FirstSeriesEpisode');

  @override
  void initState() {
    super.initState();
    _series = widget.series;
    Future.microtask(_loadData);
  }

  @override
  void dispose() {
    _firstEpisodeFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    final repo = ref.read(iptvRepositoryProvider);
    final eps = await repo.getEpisodesForSeries(
      _series.seriesName,
      playlistId: _series.playlistId,
      seriesSummary: _series,
    );
    if (mounted) {
      final seasons = eps.map((e) => e.seasonNumber ?? 1).toSet().toList()..sort();
      final inProgress = eps.where((e) => e.hasResume).toList()
        ..sort((a, b) => (b.lastWatchedMs ?? 0).compareTo(a.lastWatchedMs ?? 0));
      final defaultSeason = inProgress.isNotEmpty
          ? (inProgress.first.seasonNumber ?? 1)
          : (seasons.isNotEmpty ? seasons.first : 1);
      setState(() {
        _episodes = eps;
        _selectedSeason = defaultSeason;
        _loadingEpisodes = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _firstEpisodeFocusNode.canRequestFocus) {
          _firstEpisodeFocusNode.requestFocus();
        }
      });
    }
    if (!_series.metadataFetched) {
      final enriched = await ref
          .read(kromaControllerProvider.notifier)
          .enrichSeriesIfNeeded(_series);
      if (mounted) setState(() => _series = enriched);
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
    final screen = MediaQuery.sizeOf(context);
    final modalW = (screen.width - 40).clamp(320.0, 820.0);
    final modalH = (screen.height - 32).clamp(320.0, 620.0);

    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: modalW,
          height: modalH,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppColors.bgSurface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.borderStrong),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.75),
                blurRadius: 36,
              ),
            ],
          ),
          child: Column(
            children: [
              // Top Hero Banner
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.bgPanel,
                  border: const Border(
                    bottom: BorderSide(color: AppColors.borderSubtle),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 112,
                        height: 164,
                        child: (_series.posterUrl != null &&
                                _series.posterUrl!.startsWith('http'))
                            ? CachedNetworkImage(
                                imageUrl: _series.posterUrl!,
                                fit: BoxFit.cover,
                                errorWidget: (_, _, _) => Container(
                                  color: AppColors.bgElevated,
                                  child: const Icon(
                                    Icons.live_tv_rounded,
                                    size: 34,
                                    color: AppColors.textMuted,
                                  ),
                                ),
                              )
                            : Container(
                                color: AppColors.bgElevated,
                                child: const Icon(
                                  Icons.live_tv_rounded,
                                  size: 34,
                                  color: AppColors.textMuted,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: 18),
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
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: _series.isFavorite
                                    ? 'Quitar de favoritos'
                                    : 'Añadir a favoritos',
                                icon: Icon(
                                  _series.isFavorite
                                      ? Icons.favorite_rounded
                                      : Icons.favorite_border_rounded,
                                  color: _series.isFavorite
                                      ? AppColors.accentLive
                                      : AppColors.textSecondary,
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
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () => Navigator.of(context).pop(),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          MultiSourceRatingBreakdown(
                            compositeRating: _series.rating,
                            imdbRating: _series.imdbRating,
                            letterboxdRating5: _series.letterboxdRating,
                            tmdbRating: _series.tmdbRating,
                            voteCount: _series.voteCount,
                            loading: !_series.metadataFetched,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 7,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (_series.platform != 'Otros')
                                _InfoChip(_series.platform, cyan: true),
                              if (_series.canonicalGenre != 'Otros')
                                _InfoChip(_series.canonicalGenre),
                              if (_series.year != null)
                                _InfoChip('${_series.year}'),
                              _InfoChip(
                                _episodes.isNotEmpty
                                    ? '${seasons.length} Temp · ${_episodes.length} Ep'
                                    : (_series.episodeCount > 0
                                        ? '${_series.seasonCount} Temp · ${_series.episodeCount} Ep'
                                        : 'Serie'),
                                cyan: true,
                              ),
                              if (_series.genres != null &&
                                  _series.genres!.isNotEmpty)
                                _InfoChip(_series.genres!),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            (_series.plot != null &&
                                    _series.plot!.trim().isNotEmpty)
                                ? _series.plot!.trim()
                                : 'Selecciona una temporada y un episodio para reproducir con mejora de imagen GPU.',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              height: 1.4,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Season Selector Bar
              if (seasons.isNotEmpty)
                Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  alignment: Alignment.centerLeft,
                  decoration: const BoxDecoration(
                    color: AppColors.bgVoid,
                    border: Border(
                      bottom: BorderSide(color: AppColors.borderSubtle),
                    ),
                  ),
                  child: FocusTraversalGroup(
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                      itemCount: seasons.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) {
                        final s = seasons[idx];
                        final active = s == _selectedSeason;
                        return Center(
                          child: TvFocusable(
                            onTap: () => setState(() => _selectedSeason = s),
                            builder: (context, highlighted, focused) =>
                                AnimatedContainer(
                              duration: const Duration(milliseconds: 110),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 13,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: focused
                                    ? const Color(0xFF153654)
                                    : (active
                                        ? AppColors.accentBluePill
                                        : AppColors.bgElevated),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: (focused || active)
                                      ? AppColors.accentCyan
                                      : AppColors.borderSubtle,
                                  width: focused ? 1.8 : 1,
                                ),
                              ),
                              child: Text(
                                'Temporada $s',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: (focused || active)
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: focused
                                      ? Colors.white
                                      : (active
                                          ? AppColors.accentCyan
                                          : AppColors.textSecondary),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),

              // Episodes List
              Expanded(
                child: _loadingEpisodes
                    ? const Center(
                        child: CircularProgressIndicator(
                          color: AppColors.accentCyan,
                        ),
                      )
                    : FocusTraversalGroup(
                        child: ListView.separated(
                          padding: const EdgeInsets.all(14),
                          scrollCacheExtent:
                              const ScrollCacheExtent.pixels(600),
                          itemCount: seasonEpisodes.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (context, idx) {
                            final ep = seasonEpisodes[idx];
                            return TvFocusable(
                              focusNode:
                                  idx == 0 ? _firstEpisodeFocusNode : null,
                              onTap: () {
                                Navigator.of(context).pop();
                                ctrl.playVod(ep, seriesEpisodes: _episodes);
                              },
                              builder: (context, highlighted, focused) =>
                                  AnimatedContainer(
                                duration: const Duration(milliseconds: 110),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                                decoration: BoxDecoration(
                                  color: focused
                                      ? const Color(0xFF153654)
                                      : (highlighted
                                          ? AppColors.bgElevated
                                          : AppColors.bgPanel),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: focused
                                        ? AppColors.accentCyan
                                        : (highlighted
                                            ? AppColors.borderStrong
                                            : AppColors.borderSubtle),
                                    width: focused ? 1.6 : 1,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: focused
                                            ? AppColors.accentCyan
                                                .withValues(alpha: 0.22)
                                            : AppColors.accentBluePill,
                                        borderRadius: BorderRadius.circular(7),
                                      ),
                                      child: Text(
                                        ep.episodeCode,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.accentCyan,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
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
                                                  ? FontWeight.w700
                                                  : FontWeight.w600,
                                              color: focused
                                                  ? Colors.white
                                                  : AppColors.textPrimary,
                                            ),
                                          ),
                                          if (ep.watchProgress > 0) ...[
                                            const SizedBox(height: 5),
                                            SizedBox(
                                              width: 180,
                                              child: ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(2),
                                                child: LinearProgressIndicator(
                                                  value: ep.watchProgress,
                                                  minHeight: 3,
                                                  backgroundColor:
                                                      AppColors.borderSubtle,
                                                  valueColor:
                                                      const AlwaysStoppedAnimation<
                                                          Color>(
                                                    AppColors.accentCyan,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const Icon(
                                      Icons.play_circle_fill_rounded,
                                      color: AppColors.accentCyan,
                                      size: 26,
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
}

class _InfoChip extends StatelessWidget {
  final String text;
  final bool cyan;

  const _InfoChip(this.text, {this.cyan = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: cyan ? AppColors.accentBluePill : AppColors.bgElevated,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: cyan
              ? AppColors.accentCyan.withValues(alpha: 0.5)
              : AppColors.borderSubtle,
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: cyan ? AppColors.accentCyan : AppColors.textSecondary,
        ),
      ),
    );
  }
}
