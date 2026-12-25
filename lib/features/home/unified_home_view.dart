import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/tv_focusable.dart';
import '../../data/db/app_database.dart';
import '../../data/models/channel.dart';
import '../../data/models/epg_program.dart';
import '../../data/models/sport_event.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/live_movies_epg_service.dart';
import '../../player/iptv_player_controller.dart';
import '../mobile/mobile_theme.dart';
import '../sports/sports_provider.dart';
import '../sports/sports_tab_view.dart';
import '../sports/widgets/sports_visual_widgets.dart';
import 'home_live_movies_provider.dart';

/// Unified Live-First Home view ("En Emisión") shared across Android Mobile,
/// Windows Desktop, and Android TV. Uses immersive canvas-blended hero artwork
/// and live-first visual rails powered by real sports, EPG movie, channel, and
/// Xtream VOD art.
class UnifiedHomeView extends ConsumerStatefulWidget {
  final bool isMobile;
  final bool autoLoad;
  final VoidCallback? onFocusHeader;
  final ValueChanged<Channel> onPlayChannel;
  final ValueChanged<String> onSearchChannel;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final ValueChanged<VodItem> onResumeVod;
  final VoidCallback onSeeAllSports;
  final VoidCallback onSeeAllTv;
  final VoidCallback onSeeAllMovies;
  final VoidCallback onSeeAllSeries;
  final Future<void> Function()? onRefresh;

  const UnifiedHomeView({
    super.key,
    required this.isMobile,
    this.autoLoad = true,
    this.onFocusHeader,
    required this.onPlayChannel,
    required this.onSearchChannel,
    required this.onSelectMovie,
    required this.onSelectSeries,
    required this.onResumeVod,
    required this.onSeeAllSports,
    required this.onSeeAllTv,
    required this.onSeeAllMovies,
    required this.onSeeAllSeries,
    this.onRefresh,
  });

  @override
  ConsumerState<UnifiedHomeView> createState() => _UnifiedHomeViewState();
}

class _UnifiedHomeViewState extends ConsumerState<UnifiedHomeView> {
  @override
  void initState() {
    super.initState();
    if (widget.autoLoad) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final ctrl = ref.read(kromaControllerProvider.notifier);
        unawaited(ref.read(sportsScheduleProvider.notifier).ensureLoaded());
        unawaited(ref.read(homeLiveMoviesProvider.notifier).ensureLoaded());
        unawaited(ctrl.ensureMoviesLoaded(includeExplorerList: false));
        unawaited(ctrl.ensureSeriesLoaded(includeExplorerList: false));
      });
    }
  }

  Color get _canvas => widget.isMobile ? MobileColors.canvas : AppColors.canvas;
  Color get _surface =>
      widget.isMobile ? MobileColors.surface : AppColors.surface;
  Color get _surfaceRaised =>
      widget.isMobile ? MobileColors.surfaceRaised : AppColors.surfaceElevated;
  Color get _hairline =>
      widget.isMobile ? MobileColors.hairline : AppColors.hairline;
  Color get _hairlineStrong =>
      widget.isMobile ? MobileColors.hairlineStrong : AppColors.hairlineStrong;
  Color get _ink => widget.isMobile ? MobileColors.ink : AppColors.ink;
  Color get _inkSecondary =>
      widget.isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
  Color get _inkMuted =>
      widget.isMobile ? MobileColors.inkMuted : AppColors.inkMuted;
  Color get _accent => widget.isMobile ? MobileColors.accent : AppColors.signalAmber;

  void _handleSportAction(SportEvent event) {
    if (!event.hasChannels) {
      widget.onSearchChannel(event.searchQuery);
      return;
    }
    final variants = event.allChannelVariants;
    if (variants.length == 1) {
      widget.onPlayChannel(variants.first);
      return;
    }
    unawaited(
      showSportEventChannelPicker(
        context,
        event: event,
        isMobile: widget.isMobile,
        onPlayChannel: widget.onPlayChannel,
        onSearchChannel: widget.onSearchChannel,
      ),
    );
  }

  Future<void> _handleRefresh() async {
    if (widget.onRefresh != null) {
      await widget.onRefresh!();
    } else {
      await ref.read(kromaControllerProvider.notifier).reloadLibrary();
    }
    if (!mounted) return;
    await Future.wait([
      ref.read(sportsScheduleProvider.notifier).refresh(forceApi: true),
      ref.read(homeLiveMoviesProvider.notifier).refresh(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final homeState = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          isLoadingData: s.isLoadingData,
          isLoadingMovies: s.isLoadingMovies,
          isLoadingSeries: s.isLoadingSeries,
          movieHomeData: s.movieHomeData,
          seriesHomeData: s.seriesHomeData,
          recentChannels: s.recentChannels,
          visibleChannels: s.visibleChannels,
          nowPlayingEpg: s.nowPlayingEpg,
          playingChannelId: s.playingChannel?.id,
        ),
      ),
    );
    final sportsState = ref.watch(
      sportsScheduleProvider.select(
        (s) => (
          isLoading: s.isLoading,
          events: s.events,
        ),
      ),
    );
    final liveMoviesState = ref.watch(homeLiveMoviesProvider);

    if (homeState.isLoadingData) {
      return Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.2,
          color: _accent,
        ),
      );
    }

    final nowLocal = DateTime.now();
    final todayKey =
        nowLocal.year * 10000 + nowLocal.month * 100 + nowLocal.day;

    // 1. Continue Watching merged from movies & series, sorted by recency
    final continueWatching = <VodItem>[
      ...homeState.movieHomeData.continueWatching,
      ...homeState.seriesHomeData.continueWatching,
    ]..sort((a, b) => (b.lastWatchedMs ?? 0).compareTo(a.lastWatchedMs ?? 0));

    // 2. Sports live & today
    final liveSports = <SportEvent>[];
    final todaySports = <SportEvent>[];
    for (final e in sportsState.events) {
      if (e.isLive) {
        liveSports.add(e);
      } else if (e.isUpcoming) {
        final d = e.localDate;
        final k = d.year * 10000 + d.month * 100 + d.day;
        if (k == todayKey) {
          todaySports.add(e);
        }
      }
    }
    final railSports = <SportEvent>[
      ...liveSports,
      ...todaySports,
    ].take(14).toList(growable: false);

    // 3. Live / imminent movies on TV
    final liveTvMovies = liveMoviesState.movies;

    // 4. Live channels (recent first, falling back to visible live channels)
    final liveChannels = (homeState.recentChannels.isNotEmpty
            ? homeState.recentChannels
            : homeState.visibleChannels)
        .take(15)
        .toList(growable: false);

    // 5. Top Movies & Series from Xtream
    final topMovies =
        homeState.movieHomeData.topMovies.take(20).toList(growable: false);
    final topSeries =
        homeState.seriesHomeData.topSeries.take(20).toList(growable: false);

    // Priority-resolved Hero
    final heroItem = selectHomeHero(
      sportsEvents: sportsState.events,
      liveMovies: liveTvMovies,
      continueWatching: continueWatching,
      topMovies: topMovies,
    );

    final hPad = widget.isMobile ? 16.0 : 28.0;
    final listView = ListView(
      key: const Key('unified_home_scroll'),
      padding: EdgeInsets.only(bottom: widget.isMobile ? 28 : 40),
      physics: widget.isMobile
          ? const AlwaysScrollableScrollPhysics()
          : const ClampingScrollPhysics(),
      children: [
        // 0. Immersive Full-Bleed Hero (canvas-blended, zero flat box)
        if (heroItem != null) ...[
          _HomeFocusUpGuard(
            onMoveUp: widget.isMobile ? null : widget.onFocusHeader,
            child: _HomeHeroBanner(
              item: heroItem,
              isMobile: widget.isMobile,
              nowLocal: nowLocal,
              canvas: _canvas,
              surface: _surface,
              hairlineStrong: _hairlineStrong,
              ink: _ink,
              inkSecondary: _inkSecondary,
              accent: _accent,
              onPlaySport: _handleSportAction,
              onTuneChannel: widget.onPlayChannel,
              onSelectMovie: widget.onSelectMovie,
              onResumeVod: widget.onResumeVod,
            ),
          ),
          SizedBox(height: widget.isMobile ? 18 : 24),
        ] else
          SizedBox(height: widget.isMobile ? 8 : 16),

        // 1. Seguir viendo
        if (continueWatching.isNotEmpty) ...[
          _HomeSectionHeader(
            title: 'Seguir viendo',
            isMobile: widget.isMobile,
            horizontalPadding: hPad,
            ink: _ink,
            inkSecondary: _inkSecondary,
          ),
          SizedBox(
            height: widget.isMobile ? 162 : 182,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: hPad),
              itemCount: continueWatching.take(12).length,
              separatorBuilder: (_, _) =>
                  SizedBox(width: widget.isMobile ? 12 : 16),
              itemBuilder: (_, index) => _HomeContinueCard(
                item: continueWatching[index],
                isMobile: widget.isMobile,
                ink: _ink,
                inkSecondary: _inkSecondary,
                accent: _accent,
                onTap: () => widget.onResumeVod(continueWatching[index]),
              ),
            ),
          ),
          SizedBox(height: widget.isMobile ? 22 : 28),
        ],

        // 2. Deportes en directo y hoy
        if (railSports.isNotEmpty) ...[
          _HomeSectionHeader(
            title: liveSports.isNotEmpty
                ? 'Deportes en directo y hoy'
                : 'Deportes hoy',
            badgeCount: liveSports.isNotEmpty ? liveSports.length : null,
            badgeLive: liveSports.isNotEmpty,
            isMobile: widget.isMobile,
            horizontalPadding: hPad,
            ink: _ink,
            inkSecondary: _inkSecondary,
            onTapMore: widget.onSeeAllSports,
          ),
          SizedBox(
            height: widget.isMobile ? 222 : 240,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: hPad),
              itemCount: railSports.length,
              separatorBuilder: (_, _) =>
                  SizedBox(width: widget.isMobile ? 12 : 16),
              itemBuilder: (_, index) => _HomeSportRailCard(
                event: railSports[index],
                isMobile: widget.isMobile,
                nowLocal: nowLocal,
                surface: _surface,
                hairline: _hairline,
                ink: _ink,
                inkSecondary: _inkSecondary,
                inkMuted: _inkMuted,
                onTap: () => _handleSportAction(railSports[index]),
              ),
            ),
          ),
          SizedBox(height: widget.isMobile ? 22 : 28),
        ],

        // 3. Películas ahora en tus canales TV (EPG + Xtream/Cinemeta real art)
        if (liveTvMovies.isNotEmpty) ...[
          _HomeSectionHeader(
            title: 'Películas ahora en tus canales TV',
            isMobile: widget.isMobile,
            horizontalPadding: hPad,
            ink: _ink,
            inkSecondary: _inkSecondary,
            onTapMore: widget.onSeeAllTv,
          ),
          SizedBox(
            height: widget.isMobile ? 186 : 206,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: hPad),
              itemCount: liveTvMovies.length,
              separatorBuilder: (_, _) =>
                  SizedBox(width: widget.isMobile ? 12 : 16),
              itemBuilder: (_, index) => _HomeLiveMovieCard(
                movie: liveTvMovies[index],
                nowLocal: nowLocal,
                isMobile: widget.isMobile,
                canvas: _canvas,
                surface: _surface,
                surfaceRaised: _surfaceRaised,
                hairline: _hairline,
                ink: _ink,
                inkSecondary: _inkSecondary,
                accent: _accent,
                onTap: () => widget.onPlayChannel(liveTvMovies[index].channel),
              ),
            ),
          ),
          SizedBox(height: widget.isMobile ? 22 : 28),
        ],

        // 4. Tus canales en directo
        _HomeSectionHeader(
          title: 'Tus canales en directo',
          isMobile: widget.isMobile,
          horizontalPadding: hPad,
          ink: _ink,
          inkSecondary: _inkSecondary,
          onTapMore: widget.onSeeAllTv,
        ),
        if (liveChannels.isNotEmpty)
          SizedBox(
            height: widget.isMobile ? 126 : 136,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: hPad),
              itemCount: liveChannels.length,
              separatorBuilder: (_, _) =>
                  SizedBox(width: widget.isMobile ? 10 : 14),
              itemBuilder: (_, index) {
                final ch = liveChannels[index];
                final prog = AppDatabase.lookupLiveProgram(
                  ch,
                  homeState.nowPlayingEpg,
                );
                return _HomeLiveChannelCard(
                  channel: ch,
                  program: prog,
                  nowLocal: nowLocal,
                  isPlaying: homeState.playingChannelId == ch.id,
                  isMobile: widget.isMobile,
                  surface: _surface,
                  hairline: _hairline,
                  ink: _ink,
                  inkSecondary: _inkSecondary,
                  accent: _accent,
                  onTap: () => widget.onPlayChannel(ch),
                );
              },
            ),
          )
        else
          Padding(
            padding: EdgeInsets.symmetric(horizontal: hPad),
            child: _HomeEmptyBanner(
              icon: Icons.live_tv_rounded,
              text:
                  'Aún no hay canales en emisión. Abre TV para explorar tu lista.',
              surface: _surface,
              hairline: _hairline,
              inkSecondary: _inkSecondary,
              inkMuted: _inkMuted,
              isMobile: widget.isMobile,
              onTap: widget.onSeeAllTv,
            ),
          ),

        SizedBox(height: widget.isMobile ? 22 : 28),

        // 5. Películas de Xtream
        _HomeSectionHeader(
          title: 'Películas en Xtream',
          isMobile: widget.isMobile,
          horizontalPadding: hPad,
          ink: _ink,
          inkSecondary: _inkSecondary,
          onTapMore: topMovies.isNotEmpty ? widget.onSeeAllMovies : null,
        ),
        if (topMovies.isNotEmpty)
          SizedBox(
            height: widget.isMobile ? 236 : 256,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: hPad),
              itemCount: topMovies.length,
              separatorBuilder: (_, _) =>
                  SizedBox(width: widget.isMobile ? 10 : 14),
              itemBuilder: (_, index) => _HomeRankedMovieCard(
                rank: index + 1,
                movie: topMovies[index],
                isMobile: widget.isMobile,
                ink: _ink,
                inkSecondary: _inkSecondary,
                onTap: () => widget.onSelectMovie(topMovies[index]),
              ),
            ),
          )
        else if (homeState.isLoadingMovies)
          SizedBox(
            height: 112,
            child: Center(
              child: CircularProgressIndicator(strokeWidth: 2, color: _accent),
            ),
          )
        else
          Padding(
            padding: EdgeInsets.symmetric(horizontal: hPad),
            child: _HomeEmptyBanner(
              icon: Icons.movie_outlined,
              text: 'Añade una lista con catálogo VOD para ver películas aquí.',
              surface: _surface,
              hairline: _hairline,
              inkSecondary: _inkSecondary,
              inkMuted: _inkMuted,
              isMobile: widget.isMobile,
              onTap: widget.onSeeAllMovies,
            ),
          ),

        SizedBox(height: widget.isMobile ? 22 : 28),

        // 6. Series de Xtream
        _HomeSectionHeader(
          title: 'Series en Xtream',
          isMobile: widget.isMobile,
          horizontalPadding: hPad,
          ink: _ink,
          inkSecondary: _inkSecondary,
          onTapMore: topSeries.isNotEmpty ? widget.onSeeAllSeries : null,
        ),
        if (topSeries.isNotEmpty)
          SizedBox(
            height: widget.isMobile ? 236 : 256,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: hPad),
              itemCount: topSeries.length,
              separatorBuilder: (_, _) =>
                  SizedBox(width: widget.isMobile ? 10 : 14),
              itemBuilder: (_, index) => _HomeRankedSeriesCard(
                rank: index + 1,
                series: topSeries[index],
                isMobile: widget.isMobile,
                ink: _ink,
                inkSecondary: _inkSecondary,
                onTap: () => widget.onSelectSeries(topSeries[index]),
              ),
            ),
          )
        else if (homeState.isLoadingSeries)
          SizedBox(
            height: 112,
            child: Center(
              child: CircularProgressIndicator(strokeWidth: 2, color: _accent),
            ),
          )
        else
          Padding(
            padding: EdgeInsets.symmetric(horizontal: hPad),
            child: _HomeEmptyBanner(
              icon: Icons.video_library_outlined,
              text: 'Añade una lista con series para ver las destacadas aquí.',
              surface: _surface,
              hairline: _hairline,
              inkSecondary: _inkSecondary,
              inkMuted: _inkMuted,
              isMobile: widget.isMobile,
              onTap: widget.onSeeAllSeries,
            ),
          ),
      ],
    );

    if (widget.isMobile) {
      return RefreshIndicator(
        color: MobileColors.accent,
        backgroundColor: MobileColors.surfaceRaised,
        onRefresh: _handleRefresh,
        child: listView,
      );
    }

    return Container(
      color: _canvas,
      child: listView,
    );
  }
}

// ============================================================================
// IMMERSIVE FULL-BLEED CANVAS-BLENDED HERO
// ============================================================================

class _HomeHeroBanner extends StatelessWidget {
  final HomeHeroItem item;
  final bool isMobile;
  final DateTime nowLocal;
  final Color canvas;
  final Color surface;
  final Color hairlineStrong;
  final Color ink;
  final Color inkSecondary;
  final Color accent;
  final ValueChanged<SportEvent> onPlaySport;
  final ValueChanged<Channel> onTuneChannel;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<VodItem> onResumeVod;

  const _HomeHeroBanner({
    required this.item,
    required this.isMobile,
    required this.nowLocal,
    required this.canvas,
    required this.surface,
    required this.hairlineStrong,
    required this.ink,
    required this.inkSecondary,
    required this.accent,
    required this.onPlaySport,
    required this.onTuneChannel,
    required this.onSelectMovie,
    required this.onResumeVod,
  });

  @override
  Widget build(BuildContext context) {
    final heroHeight = isMobile ? 286.0 : 352.0;
    return RepaintBoundary(
      child: SizedBox(
        key: const Key('unified_home_hero'),
        height: heroHeight,
        width: double.infinity,
        child: switch (item) {
          LiveSportHeroItem(:final event) => _buildSportHero(context, event),
          LiveTvMovieHeroItem(:final movie) =>
            _buildLiveMovieHero(context, movie),
          ContinueWatchingHeroItem(:final item) =>
            _buildVodHero(context, item, isContinue: true),
          FeaturedVodHeroItem(:final movie) =>
            _buildVodHero(context, movie, isContinue: false),
        },
      ),
    );
  }

  Widget _buildSportHero(BuildContext context, SportEvent event) {
    final colors = event.hasMatchup
        ? resolveDiagonalTeamColors(
            homeColorHex: event.homeColorHex,
            awayColorHex: event.awayColorHex,
            isMobile: isMobile,
          )
        : (
            left: resolveCompetitionAccentColor(event.competition, event.sport)
                .withValues(alpha: 0.34),
            right: surface,
          );
    final compLogo = resolveCompetitionLogoUrl(event);
    final headline = event.hasMatchup
        ? '${event.homeTeam} vs ${event.awayTeam}'
        : parseEventPassTitle(event.title).headline;
    final channelGroup =
        event.hasChannels ? event.matchedChannels.first : null;
    final channelLabel = channelGroup != null
        ? sanitizeSportChannelName(channelGroup.displayName)
        : null;
    final variantCount = event.allChannelVariants.length;
    final detail = event.statusDetail?.trim();
    final hasClock = detail != null &&
        detail.isNotEmpty &&
        detail.toLowerCase() != 'en directo';

    return Stack(
      fit: StackFit.expand,
      children: [
        // Subdued club color planes blended cleanly into the canvas (no hard box)
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                colors.left.withValues(alpha: 0.85),
                colors.right.withValues(alpha: 0.72),
                canvas,
              ],
              stops: const [0.0, 0.56, 1.0],
            ),
          ),
        ),
        // Bottom & left directional canvas dissolve scrim
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                canvas.withValues(alpha: 0.16),
                canvas.withValues(alpha: 0.55),
                canvas.withValues(alpha: 0.94),
                canvas,
              ],
              stops: const [0.0, 0.45, 0.84, 1.0],
            ),
          ),
        ),
        // Real team crests / competition emblem framed in upper stage
        Positioned(
          top: isMobile ? 20 : 28,
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : 32,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.onAirRed,
                  borderRadius: BorderRadius.circular(AppRadii.xs),
                ),
                child: Text(
                  hasClock ? 'EN DIRECTO · $detail' : 'EN DIRECTO',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: canvas,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              if (compLogo != null && compLogo.isNotEmpty) ...[
                CachedNetworkImage(
                  imageUrl: compLogo,
                  width: 18,
                  height: 18,
                  fit: BoxFit.contain,
                  memCacheWidth: 48,
                  fadeInDuration: Duration.zero,
                  errorWidget: (_, _, _) => const SizedBox.shrink(),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  formatShortCompetitionName(event.competition),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ink.withValues(alpha: 0.9),
                  ),
                ),
              ),
            ],
          ),
        ),
        // Real crests + score centerpiece
        Positioned(
          top: isMobile ? 64 : 84,
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : 32,
          child: event.hasMatchup
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FlatTeamCrest(
                      teamName: event.homeTeam!,
                      logoUrl: event.homeLogoUrl,
                      abbr: event.homeAbbr,
                      size: isMobile ? 54 : 68,
                    ),
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: isMobile ? 16 : 24,
                      ),
                      child: Text(
                        event.hasScore
                            ? '${event.homeScore} - ${event.awayScore}'
                            : 'vs',
                        style: TextStyle(
                          fontFamily: AppFonts.display,
                          fontSize: isMobile ? 30 : 38,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: ink,
                          height: 1.0,
                        ),
                      ),
                    ),
                    FlatTeamCrest(
                      teamName: event.awayTeam!,
                      logoUrl: event.awayLogoUrl,
                      abbr: event.awayAbbr,
                      size: isMobile ? 54 : 68,
                    ),
                  ],
                )
              : Align(
                  alignment: Alignment.centerLeft,
                  child: CompetitionLogoBadge(
                    logoUrl: compLogo,
                    sport: event.sport,
                    accentColor: ink,
                    size: isMobile ? 52 : 64,
                    withWell: false,
                    isMobile: isMobile,
                  ),
                ),
        ),
        // Editorial headline, channel info & primary CTA
        Positioned(
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : 32,
          bottom: 12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                headline,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: isMobile ? 22 : 28,
                  fontWeight: FontWeight.w700,
                  color: ink,
                  height: 1.15,
                  letterSpacing: -0.3,
                ),
              ),
              if (channelLabel != null && channelLabel.isNotEmpty) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(Icons.live_tv_rounded, size: 14, color: accent),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        variantCount > 1
                            ? '$channelLabel · $variantCount señales'
                            : channelLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  _HeroActionButton(
                    key: const Key('unified_home_hero_primary_cta'),
                    icon: Icons.play_arrow_rounded,
                    label: variantCount > 1 ? 'Ver ahora ($variantCount)' : 'Ver ahora',
                    primary: true,
                    isMobile: isMobile,
                    canvas: canvas,
                    surface: surface,
                    hairlineStrong: hairlineStrong,
                    ink: ink,
                    accent: accent,
                    onTap: () => onPlaySport(event),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLiveMovieHero(BuildContext context, LiveMovieOnTv movie) {
    final artUrl = movie.preferredLandscapeArt;
    final progress = movie.progressAt(nowLocal);
    final status = movie.statusLabel(nowLocal);

    return Stack(
      fit: StackFit.expand,
      children: [
        _HeroBackdropLayer(
          imageUrl: artUrl,
          canvas: canvas,
          surface: surface,
        ),
        _HeroDirectionalScrim(canvas: canvas, isMobile: isMobile),
        Positioned(
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : 32,
          bottom: 12,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isMobile ? double.infinity : 640,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Channel badge + EN EMISIÓN
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ChannelLogoTile(
                      logoUrl: movie.channel.logoUrl,
                      channelName: movie.channel.name,
                      width: 34,
                      height: 22,
                      borderRadius: 5,
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        color: AppColors.onAirRed,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '${movie.channel.name} · $status',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: ink,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  movie.cleanTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: isMobile ? 22 : 30,
                    fontWeight: FontWeight.w700,
                    color: ink,
                    height: 1.12,
                    letterSpacing: -0.3,
                  ),
                ),
                if (movie.isLive) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: isMobile ? 220 : 280,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 4,
                        backgroundColor: Colors.white.withValues(alpha: 0.18),
                        valueColor: AlwaysStoppedAnimation(accent),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    _HeroActionButton(
                      key: const Key('unified_home_hero_primary_cta'),
                      icon: Icons.live_tv_rounded,
                      label: 'Sintonizar ahora',
                      primary: true,
                      isMobile: isMobile,
                      canvas: canvas,
                      surface: surface,
                      hairlineStrong: hairlineStrong,
                      ink: ink,
                      accent: accent,
                      onTap: () => onTuneChannel(movie.channel),
                    ),
                    if (movie.matchedVodMovie != null)
                      _HeroActionButton(
                        key: const Key('unified_home_hero_xtream_cta'),
                        icon: Icons.movie_outlined,
                        label: 'Ver en Xtream',
                        primary: false,
                        isMobile: isMobile,
                        canvas: canvas,
                        surface: surface,
                        hairlineStrong: hairlineStrong,
                        ink: ink,
                        accent: accent,
                        onTap: () => onSelectMovie(movie.matchedVodMovie!),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildVodHero(
    BuildContext context,
    VodItem vod, {
    required bool isContinue,
  }) {
    final artUrl = (vod.backdropUrl?.trim().isNotEmpty ?? false)
        ? vod.backdropUrl
        : vod.posterUrl;
    final title = vod.contentType == MediaContentType.series
        ? '${vod.seriesName ?? vod.cleanTitle} · ${vod.episodeCode}'
        : vod.cleanTitle;
    final subtitleParts = <String>[
      if (isContinue && vod.remainingTimeLabel.isNotEmpty)
        vod.remainingTimeLabel,
      if (!isContinue && vod.year != null) '${vod.year}',
      if (!isContinue &&
          vod.canonicalGenre.isNotEmpty &&
          vod.canonicalGenre != 'Otros')
        vod.canonicalGenre,
      if (vod.platform.isNotEmpty && vod.platform != 'Otros') vod.platform,
    ];

    return Stack(
      fit: StackFit.expand,
      children: [
        _HeroBackdropLayer(
          imageUrl: artUrl,
          canvas: canvas,
          surface: surface,
        ),
        _HeroDirectionalScrim(canvas: canvas, isMobile: isMobile),
        Positioned(
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : 32,
          bottom: 12,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isMobile ? double.infinity : 640,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  isContinue ? 'Seguir viendo' : 'Destacado en Xtream',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: accent,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: isMobile ? 22 : 30,
                    fontWeight: FontWeight.w700,
                    color: ink,
                    height: 1.12,
                    letterSpacing: -0.3,
                  ),
                ),
                if (subtitleParts.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    subtitleParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 13,
                      color: inkSecondary,
                    ),
                  ),
                ],
                if (isContinue && vod.watchProgress > 0) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: isMobile ? 220 : 280,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      child: LinearProgressIndicator(
                        value: vod.watchProgress,
                        minHeight: 4,
                        backgroundColor: Colors.white.withValues(alpha: 0.18),
                        valueColor: AlwaysStoppedAnimation(accent),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                _HeroActionButton(
                  key: const Key('unified_home_hero_primary_cta'),
                  icon: isContinue
                      ? Icons.play_arrow_rounded
                      : Icons.info_outline_rounded,
                  label: isContinue ? 'Continuar' : 'Ver ficha',
                  primary: true,
                  isMobile: isMobile,
                  canvas: canvas,
                  surface: surface,
                  hairlineStrong: hairlineStrong,
                  ink: ink,
                  accent: accent,
                  onTap: () =>
                      isContinue ? onResumeVod(vod) : onSelectMovie(vod),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _HeroBackdropLayer extends StatelessWidget {
  final String? imageUrl;
  final Color canvas;
  final Color surface;

  const _HeroBackdropLayer({
    required this.imageUrl,
    required this.canvas,
    required this.surface,
  });

  @override
  Widget build(BuildContext context) {
    final url = imageUrl?.trim();
    if (url == null || url.isEmpty) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [surface, canvas],
          ),
        ),
      );
    }
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      alignment: const Alignment(0, -0.2),
      memCacheWidth: 960,
      maxWidthDiskCache: 960,
      fadeInDuration: AppMotion.duration(
        context,
        const Duration(milliseconds: 180),
      ),
      placeholder: (_, _) => ColoredBox(color: surface),
      errorWidget: (_, _, _) => ColoredBox(color: surface),
    );
  }
}

class _HeroDirectionalScrim extends StatelessWidget {
  final Color canvas;
  final bool isMobile;

  const _HeroDirectionalScrim({
    required this.canvas,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                canvas.withValues(alpha: 0.12),
                canvas.withValues(alpha: 0.48),
                canvas.withValues(alpha: 0.92),
                canvas,
              ],
              stops: const [0.0, 0.42, 0.82, 1.0],
            ),
          ),
        ),
        if (!isMobile)
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  canvas.withValues(alpha: 0.88),
                  canvas.withValues(alpha: 0.35),
                  canvas.withValues(alpha: 0.0),
                ],
                stops: const [0.0, 0.48, 0.85],
              ),
            ),
          ),
      ],
    );
  }
}

class _HeroActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool primary;
  final bool isMobile;
  final Color canvas;
  final Color surface;
  final Color hairlineStrong;
  final Color ink;
  final Color accent;
  final VoidCallback onTap;

  const _HeroActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.primary,
    required this.isMobile,
    required this.canvas,
    required this.surface,
    required this.hairlineStrong,
    required this.ink,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    Widget buildChild(bool highlighted, bool focused) => AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 120),
          ),
          padding: EdgeInsets.symmetric(
            horizontal: isMobile ? 16 : 20,
            vertical: isMobile ? 10 : 11,
          ),
          decoration: BoxDecoration(
            color: primary
                ? (focused ? accent : ink)
                : (focused
                    ? AppColors.surfaceLift
                    : surface.withValues(alpha: 0.86)),
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(
              color: focused
                  ? (primary ? AppColors.focusRing : accent)
                  : (primary ? Colors.transparent : hairlineStrong),
              width: focused ? 2.0 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: primary ? canvas : ink,
              ),
              const SizedBox(width: 7),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: primary ? canvas : ink,
                ),
              ),
            ],
          ),
        );

    if (isMobile) {
      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.md),
          child: buildChild(false, false),
        ),
      );
    }

    return TvFocusable(
      onTap: onTap,
      builder: (_, highlighted, focused) => buildChild(highlighted, focused),
    );
  }
}

// ============================================================================
// RAIL SECTION HEADER & CARDS
// ============================================================================

class _HomeSectionHeader extends StatelessWidget {
  final String title;
  final int? badgeCount;
  final bool badgeLive;
  final bool isMobile;
  final double horizontalPadding;
  final Color ink;
  final Color inkSecondary;
  final VoidCallback? onTapMore;

  const _HomeSectionHeader({
    required this.title,
    this.badgeCount,
    this.badgeLive = false,
    required this.isMobile,
    required this.horizontalPadding,
    required this.ink,
    required this.inkSecondary,
    this.onTapMore,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        0,
        isMobile ? 10 : horizontalPadding,
        10,
      ),
      child: Row(
        children: [
          if (badgeLive) ...[
            Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.only(right: 8),
              decoration: const BoxDecoration(
                color: AppColors.onAirRed,
                shape: BoxShape.circle,
              ),
            ),
          ],
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: isMobile ? 18 : 19,
                fontWeight: FontWeight.w600,
                color: ink,
                letterSpacing: -0.2,
              ),
            ),
          ),
          if (badgeCount != null && badgeCount! > 0) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                color: AppColors.onAirRed.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: Text(
                '$badgeCount',
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                  color: AppColors.onAirRed,
                ),
              ),
            ),
          ],
          if (onTapMore != null)
            isMobile
                ? InkWell(
                    onTap: onTapMore,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 22,
                        color: inkSecondary,
                      ),
                    ),
                  )
                : TvFocusable(
                    onTap: onTapMore,
                    builder: (_, highlighted, focused) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: focused
                            ? AppColors.surfaceLift
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(AppRadii.pill),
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
                            'Ver todo',
                            style: TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: focused ? ink : inkSecondary,
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: focused ? ink : inkSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
        ],
      ),
    );
  }
}

class _HomeContinueCard extends StatelessWidget {
  final VodItem item;
  final bool isMobile;
  final Color ink;
  final Color inkSecondary;
  final Color accent;
  final VoidCallback onTap;

  const _HomeContinueCard({
    required this.item,
    required this.isMobile,
    required this.ink,
    required this.inkSecondary,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cardW = isMobile ? 196.0 : 228.0;
    final imgH = isMobile ? 110.0 : 128.0;
    final art = (item.backdropUrl?.trim().isNotEmpty ?? false)
        ? item.backdropUrl
        : item.posterUrl;
    final label = item.contentType == MediaContentType.series
        ? '${item.seriesName ?? item.cleanTitle} · ${item.episodeCode}'
        : item.cleanTitle;

    Widget buildBody(bool focused) => SizedBox(
          width: cardW,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: cardW,
                height: imgH,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                  border: Border.all(
                    color: focused ? AppColors.focusRing : Colors.transparent,
                    width: 2,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MobileMediaImage(
                      imageUrl: art,
                      fallbackTitle: item.cleanTitle,
                      width: cardW,
                      height: imgH,
                      borderRadius: AppRadii.md,
                    ),
                    Positioned(
                      left: 8,
                      right: 8,
                      bottom: 8,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadii.xs),
                        child: LinearProgressIndicator(
                          value: item.watchProgress,
                          minHeight: 4,
                          backgroundColor: Colors.black54,
                          valueColor: AlwaysStoppedAnimation(accent),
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
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: ink,
                ),
              ),
              if (item.remainingTimeLabel.isNotEmpty)
                Text(
                  item.remainingTimeLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: inkSecondary,
                  ),
                ),
            ],
          ),
        );

    if (isMobile) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: buildBody(false),
      );
    }
    return TvFocusable(
      onTap: onTap,
      builder: (_, _, focused) => buildBody(focused),
    );
  }
}

class _HomeSportRailCard extends StatelessWidget {
  final SportEvent event;
  final bool isMobile;
  final DateTime nowLocal;
  final Color surface;
  final Color hairline;
  final Color ink;
  final Color inkSecondary;
  final Color inkMuted;
  final VoidCallback onTap;

  const _HomeSportRailCard({
    required this.event,
    required this.isMobile,
    required this.nowLocal,
    required this.surface,
    required this.hairline,
    required this.ink,
    required this.inkSecondary,
    required this.inkMuted,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cardW = isMobile ? 248.0 : 272.0;
    final parsedPass = event.hasMatchup ? null : parseEventPassTitle(event.title);
    final headline = event.hasMatchup
        ? (event.hasScore
            ? '${event.homeTeam} ${event.homeScore} - ${event.awayScore} ${event.awayTeam}'
            : '${event.homeTeam} vs ${event.awayTeam}')
        : (parsedPass?.headline ?? event.title);
    final metaLine = formatCardMetaLine(
      event,
      sessionTag: parsedPass?.sessionTag,
    );
    final variantCount = event.allChannelVariants.length;

    Widget buildCard(bool focused) => RepaintBoundary(
          child: Container(
            width: cardW,
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(AppRadii.xl),
              border: Border.all(
                color: focused
                    ? AppColors.focusRing
                    : (event.isLive
                        ? AppColors.onAirRed.withValues(alpha: 0.35)
                        : hairline),
                width: focused ? 2.0 : 1.0,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (event.hasMatchup)
                  DiagonalMatchupArtwork(event: event, isMobile: isMobile)
                else
                  DiagonalCompetitionArtwork(event: event, isMobile: isMobile),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          headline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            fontFeatures: event.hasScore
                                ? const [FontFeature.tabularFigures()]
                                : null,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                metaLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: AppFonts.sans,
                                  fontSize: 12,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  color: inkSecondary,
                                ),
                              ),
                            ),
                            if (variantCount > 1) ...[
                              const SizedBox(width: 6),
                              Text(
                                '$variantCount señ.',
                                style: TextStyle(
                                  fontFamily: AppFonts.sans,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  color: inkMuted,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

    if (isMobile) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: buildCard(false),
      );
    }
    return TvFocusable(
      onTap: onTap,
      builder: (_, _, focused) => buildCard(focused),
    );
  }
}

/// Cinematic card for a movie airing live (or starting soon) on an IPTV channel,
/// displaying real backdrop/poster art with directional scrim, channel badge,
/// live amber progress bar, and remaining/start time.
class _HomeLiveMovieCard extends StatelessWidget {
  final LiveMovieOnTv movie;
  final DateTime nowLocal;
  final bool isMobile;
  final Color canvas;
  final Color surface;
  final Color surfaceRaised;
  final Color hairline;
  final Color ink;
  final Color inkSecondary;
  final Color accent;
  final VoidCallback onTap;

  const _HomeLiveMovieCard({
    required this.movie,
    required this.nowLocal,
    required this.isMobile,
    required this.canvas,
    required this.surface,
    required this.surfaceRaised,
    required this.hairline,
    required this.ink,
    required this.inkSecondary,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cardW = isMobile ? 236.0 : 264.0;
    final artUrl = movie.preferredLandscapeArt;
    final status = movie.statusLabel(nowLocal);
    final progress = movie.progressAt(nowLocal);

    Widget buildCard(bool focused) => RepaintBoundary(
          child: Container(
            width: cardW,
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(AppRadii.xl),
              border: Border.all(
                color: focused ? AppColors.focusRing : hairline,
                width: focused ? 2.0 : 1.0,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (artUrl != null && artUrl.trim().isNotEmpty)
                  CachedNetworkImage(
                    imageUrl: artUrl,
                    fit: BoxFit.cover,
                    memCacheWidth: 520,
                    maxWidthDiskCache: 520,
                    filterQuality: FilterQuality.low,
                    fadeInDuration: Duration.zero,
                    placeholder: (_, _) => ColoredBox(color: surfaceRaised),
                    errorWidget: (_, _, _) =>
                        _LiveMovieEditorialFallback(surface: surface, surfaceRaised: surfaceRaised),
                  )
                else
                  _LiveMovieEditorialFallback(
                    surface: surface,
                    surfaceRaised: surfaceRaised,
                  ),
                // Directional cinema scrim so channel badge and title stay WCAG AA
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        canvas.withValues(alpha: 0.42),
                        canvas.withValues(alpha: 0.18),
                        canvas.withValues(alpha: 0.88),
                        canvas.withValues(alpha: 0.96),
                      ],
                      stops: const [0.0, 0.35, 0.74, 1.0],
                    ),
                  ),
                ),
                // Top-left channel badge
                Positioned(
                  left: 10,
                  top: 10,
                  right: 10,
                  child: Row(
                    children: [
                      ChannelLogoTile(
                        logoUrl: movie.channel.logoUrl,
                        channelName: movie.channel.name,
                        width: 34,
                        height: 22,
                        borderRadius: 5,
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: canvas.withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(AppRadii.sm),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (movie.isLive) ...[
                                Container(
                                  width: 6,
                                  height: 6,
                                  margin: const EdgeInsets.only(right: 5),
                                  decoration: const BoxDecoration(
                                    color: AppColors.onAirRed,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ],
                              Flexible(
                                child: Text(
                                  movie.channel.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: AppFonts.sans,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: ink,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // Bottom title, live progress bar & remaining time
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 10,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        movie.cleanTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              status,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AppFonts.sans,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                color: movie.isLive ? accent : inkSecondary,
                              ),
                            ),
                          ),
                          if (movie.matchedVodMovie != null) ...[
                            const SizedBox(width: 8),
                            Text(
                              'Xtream',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AppFonts.sans,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: inkSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (movie.isLive) ...[
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 3,
                            backgroundColor:
                                Colors.white.withValues(alpha: 0.18),
                            valueColor: AlwaysStoppedAnimation(accent),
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

    if (isMobile) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: buildCard(false),
      );
    }
    return TvFocusable(
      onTap: onTap,
      builder: (_, _, focused) => buildCard(focused),
    );
  }
}

class _LiveMovieEditorialFallback extends StatelessWidget {
  final Color surface;
  final Color surfaceRaised;

  const _LiveMovieEditorialFallback({
    required this.surface,
    required this.surfaceRaised,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [surfaceRaised, surface],
        ),
      ),
    );
  }
}

class _HomeLiveChannelCard extends StatelessWidget {
  final Channel channel;
  final EpgProgram? program;
  final DateTime nowLocal;
  final bool isPlaying;
  final bool isMobile;
  final Color surface;
  final Color hairline;
  final Color ink;
  final Color inkSecondary;
  final Color accent;
  final VoidCallback onTap;

  const _HomeLiveChannelCard({
    required this.channel,
    required this.program,
    required this.nowLocal,
    required this.isPlaying,
    required this.isMobile,
    required this.surface,
    required this.hairline,
    required this.ink,
    required this.inkSecondary,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cardW = isMobile ? 168.0 : 196.0;
    final hasLive = program != null && program!.isLiveAt(nowLocal);
    final progress = hasLive ? program!.progressAt(nowLocal) : 0.0;

    Widget buildCard(bool focused) => Container(
          width: cardW,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(
              color: focused
                  ? AppColors.focusRing
                  : (isPlaying ? accent.withValues(alpha: 0.7) : hairline),
              width: focused ? 2.0 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ChannelLogoTile(
                    logoUrl: channel.logoUrl,
                    channelName: channel.name,
                    width: 48,
                    height: 32,
                    borderRadius: 6,
                    highlighted: isPlaying,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      channel.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isPlaying ? accent : ink,
                      ),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Text(
                program?.title ?? 'En emisión',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 12,
                  color: inkSecondary,
                ),
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                child: LinearProgressIndicator(
                  value: hasLive ? progress : 0.0,
                  minHeight: 3,
                  backgroundColor: Colors.white.withValues(alpha: 0.12),
                  valueColor: AlwaysStoppedAnimation(accent),
                ),
              ),
            ],
          ),
        );

    if (isMobile) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: buildCard(false),
      );
    }
    return TvFocusable(
      onTap: onTap,
      builder: (_, _, focused) => buildCard(focused),
    );
  }
}

class _HomeRankedMovieCard extends StatelessWidget {
  final int rank;
  final VodItem movie;
  final bool isMobile;
  final Color ink;
  final Color inkSecondary;
  final VoidCallback onTap;

  const _HomeRankedMovieCard({
    required this.rank,
    required this.movie,
    required this.isMobile,
    required this.ink,
    required this.inkSecondary,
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
    final width = isMobile ? 136.0 : 148.0;
    final imgH = isMobile ? 184.0 : 200.0;

    Widget buildBody(bool focused) => SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: imgH,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: 16,
                      right: 0,
                      top: 0,
                      bottom: 0,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(AppRadii.lg),
                          border: Border.all(
                            color: focused
                                ? AppColors.focusRing
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: MobileMediaImage(
                          imageUrl: movie.posterUrl,
                          fallbackTitle: movie.cleanTitle,
                          width: width - 16,
                          height: imgH,
                          borderRadius: AppRadii.md,
                        ),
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
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: Text(
                  movie.cleanTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ink,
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
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    color: inkSecondary,
                  ),
                ),
              ),
            ],
          ),
        );

    if (isMobile) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: buildBody(false),
      );
    }
    return TvFocusable(
      onTap: onTap,
      builder: (_, _, focused) => buildBody(focused),
    );
  }
}

class _HomeRankedSeriesCard extends StatelessWidget {
  final int rank;
  final SeriesSummary series;
  final bool isMobile;
  final Color ink;
  final Color inkSecondary;
  final VoidCallback onTap;

  const _HomeRankedSeriesCard({
    required this.rank,
    required this.series,
    required this.isMobile,
    required this.ink,
    required this.inkSecondary,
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
    final width = isMobile ? 136.0 : 148.0;
    final imgH = isMobile ? 184.0 : 200.0;
    final artUrl = (series.posterUrl?.trim().isNotEmpty ?? false)
        ? series.posterUrl
        : series.backdropUrl;

    Widget buildBody(bool focused) => SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: imgH,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: 16,
                      right: 0,
                      top: 0,
                      bottom: 0,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(AppRadii.lg),
                          border: Border.all(
                            color: focused
                                ? AppColors.focusRing
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: MobileMediaImage(
                          imageUrl: artUrl,
                          fallbackTitle: series.seriesName,
                          width: width - 16,
                          height: imgH,
                          borderRadius: AppRadii.md,
                        ),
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
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: Text(
                  series.seriesName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ink,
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
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    color: inkSecondary,
                  ),
                ),
              ),
            ],
          ),
        );

    if (isMobile) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: buildBody(false),
      );
    }
    return TvFocusable(
      onTap: onTap,
      builder: (_, _, focused) => buildBody(focused),
    );
  }
}

class _HomeEmptyBanner extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color surface;
  final Color hairline;
  final Color inkSecondary;
  final Color inkMuted;
  final bool isMobile;
  final VoidCallback onTap;

  const _HomeEmptyBanner({
    required this.icon,
    required this.text,
    required this.surface,
    required this.hairline,
    required this.inkSecondary,
    required this.inkMuted,
    required this.isMobile,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    Widget body(bool focused) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(
              color: focused ? AppColors.focusRing : hairline,
              width: focused ? 1.8 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Icon(icon, size: 20, color: inkSecondary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 13,
                    color: inkSecondary,
                  ),
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 20, color: inkMuted),
            ],
          ),
        );

    if (isMobile) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        child: body(false),
      );
    }
    return TvFocusable(
      onTap: onTap,
      builder: (_, _, focused) => body(focused),
    );
  }
}

class _HomeFocusUpGuard extends StatelessWidget {
  final VoidCallback? onMoveUp;
  final Widget child;

  const _HomeFocusUpGuard({this.onMoveUp, required this.child});

  @override
  Widget build(BuildContext context) {
    if (onMoveUp == null) return child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowUp) {
          onMoveUp!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: child,
    );
  }
}
