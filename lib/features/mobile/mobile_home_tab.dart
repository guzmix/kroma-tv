import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/channel.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/account_sync_service.dart';
import '../../player/iptv_player_controller.dart';
import 'mobile_theme.dart';

class MobileHomeTab extends ConsumerWidget {
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenAccount;
  final VoidCallback onOpenSettings;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final ValueChanged<Channel> onSelectRecentChannel;
  final ValueChanged<VodItem> onResumeVod;
  final VoidCallback onSeeAllMovies;
  final VoidCallback onSeeAllSeries;
  final VoidCallback onSeeAllTv;

  const MobileHomeTab({
    super.key,
    required this.onOpenSearch,
    required this.onOpenAccount,
    required this.onOpenSettings,
    required this.onSelectMovie,
    required this.onSelectSeries,
    required this.onSelectRecentChannel,
    required this.onResumeVod,
    required this.onSeeAllMovies,
    required this.onSeeAllSeries,
    required this.onSeeAllTv,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final homeState = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          isLoadingData: s.isLoadingData,
          isLoadingMovies: s.isLoadingMovies,
          isLoadingSeries: s.isLoadingSeries,
          movieHomeData: s.movieHomeData,
          seriesHomeData: s.seriesHomeData,
          recentChannels: s.recentChannels,
          playingChannelId: s.playingChannel?.id,
        ),
      ),
    );
    final isSignedIn = ref.watch(
      accountSyncProvider.select((s) => s.isSignedIn),
    );
    final topMovies = homeState.movieHomeData.topMovies.take(25).toList();
    final topSeries = homeState.seriesHomeData.topSeries.take(25).toList();
    final recentChannels = homeState.recentChannels.take(15).toList();

    // Merge continue watching from movies & series, sorted by most recent
    final continueWatching = <VodItem>[
      ...homeState.movieHomeData.continueWatching,
      ...homeState.seriesHomeData.continueWatching,
    ]..sort((a, b) => (b.lastWatchedMs ?? 0).compareTo(a.lastWatchedMs ?? 0));

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _HomeTopBar(
            isSignedIn: isSignedIn,
            onOpenSearch: onOpenSearch,
            onOpenAccount: onOpenAccount,
            onOpenSettings: onOpenSettings,
          ),
          Expanded(
            child: homeState.isLoadingData
                ? const Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: MobileColors.accent,
                    ),
                  )
                : RefreshIndicator(
                    color: MobileColors.accent,
                    backgroundColor: MobileColors.surfaceRaised,
                    onRefresh: () => ref
                        .read(kromaControllerProvider.notifier)
                        .reloadLibrary(),
                    child: ListView(
                      padding: const EdgeInsets.only(top: 6, bottom: 28),
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        // 1. 25 películas del día
                        _SectionHeader(
                          title: '25 películas del día',
                          onTapMore: topMovies.isNotEmpty ? onSeeAllMovies : null,
                        ),
                        if (topMovies.isNotEmpty)
                          SizedBox(
                            height: 238,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              itemCount: topMovies.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 10),
                              itemBuilder: (_, index) => _RankedMovieCard(
                                rank: index + 1,
                                movie: topMovies[index],
                                onTap: () => onSelectMovie(topMovies[index]),
                              ),
                            ),
                          )
                        else if (homeState.isLoadingMovies)
                          const SizedBox(
                            height: 120,
                            child: Center(
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: MobileColors.accent,
                              ),
                            ),
                          )
                        else
                          const _InlineEmptyHint(
                            text: 'Añade una lista con catálogo VOD para ver las 25 películas del día.',
                          ),

                        const SizedBox(height: 22),

                        // 2. 25 series del día (vertical 2:3 posters matching pelis)
                        _SectionHeader(
                          title: '25 series del día',
                          onTapMore: topSeries.isNotEmpty ? onSeeAllSeries : null,
                        ),
                        if (topSeries.isNotEmpty)
                          SizedBox(
                            height: 238,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              itemCount: topSeries.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 10),
                              itemBuilder: (_, index) => _RankedSeriesCard(
                                rank: index + 1,
                                series: topSeries[index],
                                onTap: () => onSelectSeries(topSeries[index]),
                              ),
                            ),
                          )
                        else if (homeState.isLoadingSeries)
                          const SizedBox(
                            height: 120,
                            child: Center(
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: MobileColors.accent,
                              ),
                            ),
                          )
                        else
                          const _InlineEmptyHint(
                            text: 'Añade una lista con series para ver las 25 series del día.',
                          ),

                        const SizedBox(height: 22),

                        // 3. Canales de televisión recientes
                        _SectionHeader(
                          title: 'Canales de televisión recientes',
                          onTapMore: onSeeAllTv,
                        ),
                        if (recentChannels.isNotEmpty)
                          SizedBox(
                            height: 104,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              itemCount: recentChannels.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 10),
                              itemBuilder: (_, index) {
                                final ch = recentChannels[index];
                                final isPlaying =
                                    homeState.playingChannelId == ch.id;
                                return _RecentChannelCard(
                                  channel: ch,
                                  isPlaying: isPlaying,
                                  onTap: () => onSelectRecentChannel(ch),
                                );
                              },
                            ),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: InkWell(
                              onTap: onSeeAllTv,
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 14,
                                ),
                                decoration: BoxDecoration(
                                  color: MobileColors.surface,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: MobileColors.hairline,
                                  ),
                                ),
                                child: const Row(
                                  children: [
                                    Icon(
                                      Icons.live_tv_rounded,
                                      size: 20,
                                      color: MobileColors.inkSecondary,
                                    ),
                                    SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        'Aún no has visto canales. Abre TV en vivo para empezar.',
                                        style: TextStyle(
                                          fontFamily: AppFonts.sans,
                                          fontSize: 13,
                                          color: MobileColors.inkSecondary,
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: 20,
                                      color: MobileColors.inkMuted,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                        // 4. Seguir viendo (shown only when user has active VOD resume)
                        if (continueWatching.isNotEmpty) ...[
                          const SizedBox(height: 22),
                          const _SectionHeader(title: 'Seguir viendo'),
                          SizedBox(
                            height: 156,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              itemCount: continueWatching.take(12).length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 12),
                              itemBuilder: (_, index) => _ContinueWatchingCard(
                                item: continueWatching[index],
                                onTap: () =>
                                    onResumeVod(continueWatching[index]),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _HomeTopBar extends StatelessWidget {
  final bool isSignedIn;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenAccount;
  final VoidCallback onOpenSettings;

  const _HomeTopBar({
    required this.isSignedIn,
    required this.onOpenSearch,
    required this.onOpenAccount,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
      child: Row(
        children: [
          const KromaWordmark(),
          const Spacer(),
          IconButton(
            onPressed: onOpenSearch,
            tooltip: 'Buscar',
            icon: const Icon(
              Icons.search_rounded,
              color: MobileColors.ink,
              size: 24,
            ),
          ),
          IconButton(
            onPressed: onOpenAccount,
            tooltip: isSignedIn ? 'Cuenta sincronizada' : 'Iniciar sesión',
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  isSignedIn
                      ? Icons.account_circle_rounded
                      : Icons.account_circle_outlined,
                  color: isSignedIn ? MobileColors.accent : MobileColors.ink,
                  size: 24,
                ),
                if (isSignedIn)
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: MobileColors.playingGreen,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: MobileColors.canvas,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            onPressed: onOpenSettings,
            tooltip: 'Ajustes',
            icon: const Icon(
              Icons.settings_outlined,
              color: MobileColors.ink,
              size: 23,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final VoidCallback? onTapMore;

  const _SectionHeader({required this.title, this.onTapMore});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 12, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: MobileColors.ink,
                letterSpacing: -0.2,
              ),
            ),
          ),
          if (onTapMore != null)
            InkWell(
              onTap: onTapMore,
              borderRadius: BorderRadius.circular(8),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 22,
                  color: MobileColors.inkSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RankedMovieCard extends StatelessWidget {
  final int rank;
  final VodItem movie;
  final VoidCallback onTap;

  const _RankedMovieCard({
    required this.rank,
    required this.movie,
    required this.onTap,
  });

  String get _subtitle {
    final raw = movie.genres?.trim();
    if (raw != null && raw.isNotEmpty) {
      return raw.replaceAll(',', ' · ');
    }
    if (movie.canonicalGenre.isNotEmpty && movie.canonicalGenre != 'Otros') {
      return movie.year != null
          ? '${movie.canonicalGenre} · ${movie.year}'
          : movie.canonicalGenre;
    }
    return movie.year?.toString() ?? movie.platform;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 136,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 184,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 16,
                    right: 0,
                    top: 0,
                    bottom: 0,
                    child: MobileMediaImage(
                      imageUrl: movie.posterUrl,
                      fallbackTitle: movie.cleanTitle,
                      width: 120,
                      height: 184,
                      borderRadius: 10,
                    ),
                  ),
                  Positioned(
                    left: -1,
                    top: 4,
                    child: OutlinedRankNumber(
                      rank: rank,
                      fontSize: rank >= 10 ? 44 : 52,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 7),
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Text(
                movie.cleanTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: MobileColors.ink,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Text(
                _subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 11.5,
                  color: MobileColors.inkSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RankedSeriesCard extends StatelessWidget {
  final int rank;
  final SeriesSummary series;
  final VoidCallback onTap;

  const _RankedSeriesCard({
    required this.rank,
    required this.series,
    required this.onTap,
  });

  String get _subtitle {
    final raw = series.genres?.trim();
    if (raw != null && raw.isNotEmpty) {
      return raw.replaceAll(',', ' · ');
    }
    if (series.canonicalGenre.isNotEmpty && series.canonicalGenre != 'Otros') {
      return series.year != null
          ? '${series.canonicalGenre} · ${series.year}'
          : series.canonicalGenre;
    }
    return '${series.seasonCount} temp.';
  }

  @override
  Widget build(BuildContext context) {
    final artUrl = (series.posterUrl?.isNotEmpty ?? false)
        ? series.posterUrl
        : series.backdropUrl;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 136,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 184,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 16,
                    right: 0,
                    top: 0,
                    bottom: 0,
                    child: MobileMediaImage(
                      imageUrl: artUrl,
                      fallbackTitle: series.seriesName,
                      width: 120,
                      height: 184,
                      borderRadius: 10,
                    ),
                  ),
                  Positioned(
                    left: -1,
                    top: 4,
                    child: OutlinedRankNumber(
                      rank: rank,
                      fontSize: rank >= 10 ? 44 : 52,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 7),
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Text(
                series.seriesName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: MobileColors.ink,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Text(
                _subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 11.5,
                  color: MobileColors.inkSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecentChannelCard extends StatelessWidget {
  final Channel channel;
  final bool isPlaying;
  final VoidCallback onTap;

  const _RecentChannelCard({
    required this.channel,
    required this.isPlaying,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 112,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ChannelLogoTile(
              logoUrl: channel.logoUrl,
              channelName: channel.name,
              width: 112,
              height: 70,
              borderRadius: 10,
              highlighted: isPlaying,
            ),
            const SizedBox(height: 7),
            Text(
              channel.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 11.5,
                fontWeight: isPlaying ? FontWeight.w600 : FontWeight.w500,
                color: isPlaying ? MobileColors.accent : MobileColors.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ContinueWatchingCard extends StatelessWidget {
  final VodItem item;
  final VoidCallback onTap;

  const _ContinueWatchingCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final art = (item.backdropUrl?.isNotEmpty ?? false)
        ? item.backdropUrl
        : item.posterUrl;
    final label = item.contentType == MediaContentType.series
        ? '${item.seriesName ?? item.cleanTitle} · ${item.episodeCode}'
        : item.cleanTitle;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 196,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 196,
              height: 110,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MobileMediaImage(
                    imageUrl: art,
                    fallbackTitle: item.cleanTitle,
                    width: 196,
                    height: 110,
                    borderRadius: 10,
                  ),
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: item.watchProgress,
                        minHeight: 3.5,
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
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: MobileColors.ink,
              ),
            ),
            if (item.remainingTimeLabel.isNotEmpty)
              Text(
                item.remainingTimeLabel,
                maxLines: 1,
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

class _InlineEmptyHint extends StatelessWidget {
  final String text;
  const _InlineEmptyHint({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: MobileColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: MobileColors.hairline),
        ),
        child: Text(
          text,
          style: const TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 13,
            color: MobileColors.inkSecondary,
          ),
        ),
      ),
    );
  }
}
