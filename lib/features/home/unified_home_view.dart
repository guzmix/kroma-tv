import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../../core/utils/platform_capabilities.dart';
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

class _HomePalette {
  final Color canvas;
  final Color surface;
  final Color surfaceRaised;
  final Color hairline;
  final Color hairlineStrong;
  final Color ink;
  final Color inkSecondary;
  final Color inkMuted;
  final Color accent;
  final double horizontalPad;

  const _HomePalette({
    required this.canvas,
    required this.surface,
    required this.surfaceRaised,
    required this.hairline,
    required this.hairlineStrong,
    required this.ink,
    required this.inkSecondary,
    required this.inkMuted,
    required this.accent,
    required this.horizontalPad,
  });

  factory _HomePalette.forPlatform(bool isMobile) {
    if (isMobile) {
      return const _HomePalette(
        canvas: MobileColors.canvas,
        surface: MobileColors.surface,
        surfaceRaised: MobileColors.surfaceRaised,
        hairline: MobileColors.hairline,
        hairlineStrong: MobileColors.hairlineStrong,
        ink: MobileColors.ink,
        inkSecondary: MobileColors.inkSecondary,
        inkMuted: MobileColors.inkMuted,
        accent: MobileColors.accent,
        horizontalPad: 16,
      );
    }
    return const _HomePalette(
      canvas: AppColors.canvas,
      surface: AppColors.surface,
      surfaceRaised: AppColors.surfaceElevated,
      hairline: AppColors.hairline,
      hairlineStrong: AppColors.hairlineStrong,
      ink: AppColors.ink,
      inkSecondary: AppColors.inkSecondary,
      inkMuted: AppColors.inkMuted,
      accent: AppColors.signalAmber,
      horizontalPad: 28,
    );
  }
}

/// Unified Live-First Home view ("En Emisión") shared across Android Mobile,
/// Windows Desktop, and Android TV. Uses lazy slivers with section-isolated
/// Riverpod subscriptions and a rotating canvas-blended Hero carousel.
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
  Timer? _deferredLiveMoviesTimer;

  @override
  void initState() {
    super.initState();
    if (widget.autoLoad) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final ctrl = ref.read(kromaControllerProvider.notifier);
        final nowUtc = DateTime.now().toUtc();

        final sportsState = ref.read(sportsScheduleProvider);
        final sportsFresh = !sportsState.isLoading &&
            sportsState.lastUpdatedUtc != null &&
            nowUtc.difference(sportsState.lastUpdatedUtc!) <
                const Duration(minutes: 3);
        if (!sportsFresh) {
          unawaited(
            ref
                .read(sportsScheduleProvider.notifier)
                .ensureLoaded(fullWeek: false),
          );
        }

        unawaited(
          ctrl.ensureMoviesLoaded(
            includeExplorerList: false,
            silent: true,
            liteOnly: true,
          ),
        );
        unawaited(
          ctrl.ensureSeriesLoaded(
            includeExplorerList: false,
            silent: true,
            liteOnly: true,
          ),
        );

        final liveMoviesState = ref.read(homeLiveMoviesProvider);
        final liveMoviesFresh = !liveMoviesState.isLoading &&
            liveMoviesState.lastUpdatedUtc != null &&
            nowUtc.difference(liveMoviesState.lastUpdatedUtc!) <
                const Duration(minutes: 3);
        if (!liveMoviesFresh) {
          // Stagger live-movies EPG extraction so two full-playlist channel
          // snapshots never coexist in RAM on Android TV.
          _deferredLiveMoviesTimer?.cancel();
          _deferredLiveMoviesTimer = Timer(
            const Duration(milliseconds: 350),
            () {
              if (!mounted) return;
              unawaited(
                ref.read(homeLiveMoviesProvider.notifier).ensureLoaded(),
              );
            },
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _deferredLiveMoviesTimer?.cancel();
    super.dispose();
  }

  void _handleSportAction(SportEvent event) {
    if (!event.hasChannels) {
      unawaited(
        showSportEventChannelPicker(
          context,
          event: event,
          isMobile: widget.isMobile,
          onPlayChannel: widget.onPlayChannel,
          onSearchChannel: widget.onSearchChannel,
        ),
      );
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
      ref
          .read(sportsScheduleProvider.notifier)
          .refresh(forceApi: true, fullWeek: false),
      ref.read(homeLiveMoviesProvider.notifier).refresh(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final palette = _HomePalette.forPlatform(widget.isMobile);
    final isLoadingData = ref.watch(
      kromaControllerProvider.select((s) => s.isLoadingData),
    );

    if (isLoadingData) {
      return Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.2,
          color: palette.accent,
        ),
      );
    }

    final scrollView = CustomScrollView(
      key: const Key('unified_home_scroll'),
      scrollCacheExtent: PlatformCapabilities.isAndroidTv
          ? const ScrollCacheExtent.pixels(100)
          : null,
      physics: widget.isMobile
          ? const AlwaysScrollableScrollPhysics()
          : const ClampingScrollPhysics(),
      slivers: [
        // 0. Immersive Full-Bleed Rotating Hero Carousel (isolated rebuilds)
        SliverToBoxAdapter(
          child: _HomeHeroSection(
            isMobile: widget.isMobile,
            palette: palette,
            onFocusHeader: widget.onFocusHeader,
            onPlaySport: _handleSportAction,
            onTuneChannel: widget.onPlayChannel,
            onSelectMovie: widget.onSelectMovie,
            onSelectSeries: widget.onSelectSeries,
            onResumeVod: widget.onResumeVod,
          ),
        ),

        // 1. Seguir viendo (isolated rebuilds)
        SliverToBoxAdapter(
          child: _HomeContinueWatchingSection(
            isMobile: widget.isMobile,
            palette: palette,
            onResumeVod: widget.onResumeVod,
          ),
        ),

        // 2. Deportes en directo y hoy (isolated rebuilds)
        SliverToBoxAdapter(
          child: _HomeSportsSection(
            isMobile: widget.isMobile,
            palette: palette,
            onPlaySport: _handleSportAction,
            onSeeAllSports: widget.onSeeAllSports,
          ),
        ),

        // 3. Películas ahora en tus canales TV (isolated rebuilds)
        SliverToBoxAdapter(
          child: _HomeLiveMoviesSection(
            isMobile: widget.isMobile,
            palette: palette,
            onPlayChannel: widget.onPlayChannel,
            onSeeAllTv: widget.onSeeAllTv,
          ),
        ),

        // 4. Tus canales en directo — deduplicados por orden de grupos IPTV
        SliverToBoxAdapter(
          child: _HomeLiveChannelsSection(
            isMobile: widget.isMobile,
            palette: palette,
            onPlayChannel: widget.onPlayChannel,
            onSeeAllTv: widget.onSeeAllTv,
          ),
        ),

        // 5. Películas en Xtream (isolated rebuilds)
        SliverToBoxAdapter(
          child: _HomeTopMoviesSection(
            isMobile: widget.isMobile,
            palette: palette,
            onSelectMovie: widget.onSelectMovie,
            onSeeAllMovies: widget.onSeeAllMovies,
          ),
        ),

        // 6. Series en Xtream (isolated rebuilds)
        SliverToBoxAdapter(
          child: _HomeTopSeriesSection(
            isMobile: widget.isMobile,
            palette: palette,
            onSelectSeries: widget.onSelectSeries,
            onSeeAllSeries: widget.onSeeAllSeries,
          ),
        ),

        SliverToBoxAdapter(
          child: SizedBox(height: widget.isMobile ? 28 : 40),
        ),
      ],
    );

    if (widget.isMobile) {
      return RefreshIndicator(
        color: MobileColors.accent,
        backgroundColor: MobileColors.surfaceRaised,
        onRefresh: _handleRefresh,
        child: scrollView,
      );
    }

    return Container(
      color: palette.canvas,
      child: scrollView,
    );
  }
}

// ============================================================================
// ISOLATED SECTION CONSUMERS (ZERO CROSS-RAIL REBUILDS)
// ============================================================================

class _HomeHeroSection extends ConsumerWidget {
  final bool isMobile;
  final _HomePalette palette;
  final VoidCallback? onFocusHeader;
  final ValueChanged<SportEvent> onPlaySport;
  final ValueChanged<Channel> onTuneChannel;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final ValueChanged<VodItem> onResumeVod;

  const _HomeHeroSection({
    required this.isMobile,
    required this.palette,
    required this.onFocusHeader,
    required this.onPlaySport,
    required this.onTuneChannel,
    required this.onSelectMovie,
    required this.onSelectSeries,
    required this.onResumeVod,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vodState = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          movieContinue: s.movieHomeData.continueWatching,
          seriesContinue: s.seriesHomeData.continueWatching,
          topMovies: s.movieHomeData.topMovies,
          topSeries: s.seriesHomeData.topSeries,
        ),
      ),
    );
    final sportsEvents = ref.watch(
      sportsScheduleProvider.select((s) => s.events),
    );
    final liveTvMovies = ref.watch(
      homeLiveMoviesProvider.select((s) => s.movies),
    );

    final continueWatching = <VodItem>[
      ...vodState.movieContinue,
      ...vodState.seriesContinue,
    ]..sort((a, b) => (b.lastWatchedMs ?? 0).compareTo(a.lastWatchedMs ?? 0));

    final slides = selectHomeHeroSlides(
      sportsEvents: sportsEvents,
      liveMovies: liveTvMovies,
      continueWatching: continueWatching,
      topMovies: vodState.topMovies.take(12).toList(growable: false),
      topSeries: vodState.topSeries.take(12).toList(growable: false),
      maxSlides: PlatformCapabilities.isAndroidTv ? 4 : 6,
    );

    if (slides.isEmpty) {
      return SizedBox(height: isMobile ? 8 : 16);
    }

    return Padding(
      padding: EdgeInsets.only(bottom: isMobile ? 18 : 24),
      child: _HomeFocusUpGuard(
        onMoveUp: isMobile ? null : onFocusHeader,
        child: _HomeHeroCarousel(
          slides: slides,
          isMobile: isMobile,
          palette: palette,
          onPlaySport: onPlaySport,
          onTuneChannel: onTuneChannel,
          onSelectMovie: onSelectMovie,
          onSelectSeries: onSelectSeries,
          onResumeVod: onResumeVod,
        ),
      ),
    );
  }
}

class _HomeContinueWatchingSection extends ConsumerWidget {
  final bool isMobile;
  final _HomePalette palette;
  final ValueChanged<VodItem> onResumeVod;

  const _HomeContinueWatchingSection({
    required this.isMobile,
    required this.palette,
    required this.onResumeVod,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          movies: s.movieHomeData.continueWatching,
          series: s.seriesHomeData.continueWatching,
        ),
      ),
    );
    final continueWatching = <VodItem>[
      ...data.movies,
      ...data.series,
    ]..sort((a, b) => (b.lastWatchedMs ?? 0).compareTo(a.lastWatchedMs ?? 0));

    if (continueWatching.isEmpty) return const SizedBox.shrink();

    final visible = continueWatching
        .take(PlatformCapabilities.isAndroidTv ? 10 : 12)
        .toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _HomeSectionHeader(
          title: 'Seguir viendo',
          isMobile: isMobile,
          horizontalPadding: palette.horizontalPad,
          ink: palette.ink,
          inkSecondary: palette.inkSecondary,
        ),
        SizedBox(
          height: isMobile ? 162 : 182,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: palette.horizontalPad),
            itemCount: visible.length,
            separatorBuilder: (_, _) => SizedBox(width: isMobile ? 12 : 16),
            itemBuilder: (_, index) => _HomeContinueCard(
              item: visible[index],
              isMobile: isMobile,
              ink: palette.ink,
              inkSecondary: palette.inkSecondary,
              accent: palette.accent,
              onTap: () => onResumeVod(visible[index]),
            ),
          ),
        ),
        SizedBox(height: isMobile ? 22 : 28),
      ],
    );
  }
}

class _HomeSportsSection extends ConsumerWidget {
  final bool isMobile;
  final _HomePalette palette;
  final ValueChanged<SportEvent> onPlaySport;
  final VoidCallback onSeeAllSports;

  const _HomeSportsSection({
    required this.isMobile,
    required this.palette,
    required this.onPlaySport,
    required this.onSeeAllSports,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final events = ref.watch(sportsScheduleProvider.select((s) => s.events));
    if (events.isEmpty) return const SizedBox.shrink();

    final nowLocal = DateTime.now();
    final todayKey =
        nowLocal.year * 10000 + nowLocal.month * 100 + nowLocal.day;

    final liveSports = <SportEvent>[];
    final todaySports = <SportEvent>[];
    for (final e in events) {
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
    ].take(PlatformCapabilities.isAndroidTv ? 12 : 14).toList(growable: false);
    if (railSports.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _HomeSectionHeader(
          title: liveSports.isNotEmpty
              ? 'Deportes en directo y hoy'
              : 'Deportes hoy',
          badgeCount: liveSports.isNotEmpty ? liveSports.length : null,
          badgeLive: liveSports.isNotEmpty,
          isMobile: isMobile,
          horizontalPadding: palette.horizontalPad,
          ink: palette.ink,
          inkSecondary: palette.inkSecondary,
          onTapMore: onSeeAllSports,
        ),
        SizedBox(
          height: isMobile ? 236 : 254,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: palette.horizontalPad),
            itemCount: railSports.length,
            separatorBuilder: (_, _) => SizedBox(width: isMobile ? 12 : 16),
            itemBuilder: (_, index) => _HomeSportRailCard(
              event: railSports[index],
              isMobile: isMobile,
              nowLocal: nowLocal,
              surface: palette.surface,
              hairline: palette.hairline,
              ink: palette.ink,
              inkSecondary: palette.inkSecondary,
              inkMuted: palette.inkMuted,
              accent: palette.accent,
              onTap: () => onPlaySport(railSports[index]),
            ),
          ),
        ),
        SizedBox(height: isMobile ? 22 : 28),
      ],
    );
  }
}

class _HomeLiveMoviesSection extends ConsumerWidget {
  final bool isMobile;
  final _HomePalette palette;
  final ValueChanged<Channel> onPlayChannel;
  final VoidCallback onSeeAllTv;

  const _HomeLiveMoviesSection({
    required this.isMobile,
    required this.palette,
    required this.onPlayChannel,
    required this.onSeeAllTv,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liveTvMovies = ref.watch(
      homeLiveMoviesProvider.select((s) => s.movies),
    );
    if (liveTvMovies.isEmpty) return const SizedBox.shrink();

    final nowLocal = DateTime.now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _HomeSectionHeader(
          title: 'Películas ahora en tus canales TV',
          isMobile: isMobile,
          horizontalPadding: palette.horizontalPad,
          ink: palette.ink,
          inkSecondary: palette.inkSecondary,
          onTapMore: onSeeAllTv,
        ),
        SizedBox(
          height: isMobile ? 186 : 206,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: palette.horizontalPad),
            itemCount: liveTvMovies.length,
            separatorBuilder: (_, _) => SizedBox(width: isMobile ? 12 : 16),
            itemBuilder: (_, index) => _HomeLiveMovieCard(
              movie: liveTvMovies[index],
              nowLocal: nowLocal,
              isMobile: isMobile,
              canvas: palette.canvas,
              surface: palette.surface,
              surfaceRaised: palette.surfaceRaised,
              hairline: palette.hairline,
              ink: palette.ink,
              inkSecondary: palette.inkSecondary,
              accent: palette.accent,
              onTap: () => onPlayChannel(liveTvMovies[index].channel),
            ),
          ),
        ),
        SizedBox(height: isMobile ? 22 : 28),
      ],
    );
  }
}

class _HomeLiveChannelsSection extends ConsumerWidget {
  final bool isMobile;
  final _HomePalette palette;
  final ValueChanged<Channel> onPlayChannel;
  final VoidCallback onSeeAllTv;

  const _HomeLiveChannelsSection({
    required this.isMobile,
    required this.palette,
    required this.onPlayChannel,
    required this.onSeeAllTv,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channelState = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          recentChannels: s.recentChannels,
          visibleChannels: s.visibleChannels,
          groups: s.groups,
          nowPlayingEpg: s.nowPlayingEpg,
          playingChannelId: s.playingChannel?.id,
        ),
      ),
    );
    final preferredChannelsByKey = ref.watch(
      homeLiveMoviesProvider.select((s) => s.preferredChannelsByKey),
    );

    final primary = channelState.recentChannels.isNotEmpty
        ? channelState.recentChannels
        : channelState.visibleChannels;
    final catalog = preferredChannelsByKey.isNotEmpty
        ? preferredChannelsByKey.values.toList(growable: false)
        : channelState.visibleChannels.take(40).toList(growable: false);

    final liveChannels = deduplicateHomeChannels(
      primaryChannels: primary,
      catalogChannels: catalog,
      groups: channelState.groups,
      limit: PlatformCapabilities.isAndroidTv ? 12 : 15,
    );

    final nowLocal = DateTime.now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _HomeSectionHeader(
          title: 'Tus canales en directo',
          isMobile: isMobile,
          horizontalPadding: palette.horizontalPad,
          ink: palette.ink,
          inkSecondary: palette.inkSecondary,
          onTapMore: onSeeAllTv,
        ),
        if (liveChannels.isNotEmpty)
          SizedBox(
            height: isMobile ? 132 : 144,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: palette.horizontalPad),
              itemCount: liveChannels.length,
              separatorBuilder: (_, _) => SizedBox(width: isMobile ? 10 : 14),
              itemBuilder: (_, index) {
                final ch = liveChannels[index];
                final prog = AppDatabase.lookupLiveProgram(
                  ch,
                  channelState.nowPlayingEpg,
                );
                return _HomeLiveChannelCard(
                  key: Key('home_live_channel_card_${ch.id ?? index}'),
                  channel: ch,
                  program: prog,
                  nowLocal: nowLocal,
                  isPlaying: channelState.playingChannelId == ch.id,
                  isMobile: isMobile,
                  canvas: palette.canvas,
                  hairlineStrong: palette.hairlineStrong,
                  ink: palette.ink,
                  inkSecondary: palette.inkSecondary,
                  accent: palette.accent,
                  onTap: () => onPlayChannel(ch),
                );
              },
            ),
          )
        else
          Padding(
            padding: EdgeInsets.symmetric(horizontal: palette.horizontalPad),
            child: _HomeEmptyBanner(
              icon: Icons.live_tv_rounded,
              text:
                  'Aún no hay canales en emisión. Abre TV para explorar tu lista.',
              surface: palette.surface,
              hairline: palette.hairline,
              inkSecondary: palette.inkSecondary,
              inkMuted: palette.inkMuted,
              isMobile: isMobile,
              onTap: onSeeAllTv,
            ),
          ),
        SizedBox(height: isMobile ? 22 : 28),
      ],
    );
  }
}

class _HomeTopMoviesSection extends ConsumerWidget {
  final bool isMobile;
  final _HomePalette palette;
  final ValueChanged<VodItem> onSelectMovie;
  final VoidCallback onSeeAllMovies;

  const _HomeTopMoviesSection({
    required this.isMobile,
    required this.palette,
    required this.onSelectMovie,
    required this.onSeeAllMovies,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          isLoading: s.isLoadingMovies,
          topMovies: s.movieHomeData.topMovies,
        ),
      ),
    );
    final topMovies = data.topMovies
        .take(PlatformCapabilities.isAndroidTv ? 12 : 20)
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _HomeSectionHeader(
          title: 'Películas en Xtream',
          isMobile: isMobile,
          horizontalPadding: palette.horizontalPad,
          ink: palette.ink,
          inkSecondary: palette.inkSecondary,
          onTapMore: topMovies.isNotEmpty ? onSeeAllMovies : null,
        ),
        if (topMovies.isNotEmpty)
          SizedBox(
            height: isMobile ? 236 : 256,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: palette.horizontalPad),
              itemCount: topMovies.length,
              separatorBuilder: (_, _) => SizedBox(width: isMobile ? 10 : 14),
              itemBuilder: (_, index) => _HomeRankedMovieCard(
                rank: index + 1,
                movie: topMovies[index],
                isMobile: isMobile,
                ink: palette.ink,
                inkSecondary: palette.inkSecondary,
                onTap: () => onSelectMovie(topMovies[index]),
              ),
            ),
          )
        else if (data.isLoading)
          SizedBox(
            height: 112,
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: palette.accent,
              ),
            ),
          )
        else
          Padding(
            padding: EdgeInsets.symmetric(horizontal: palette.horizontalPad),
            child: _HomeEmptyBanner(
              icon: Icons.movie_outlined,
              text: 'Añade una lista con catálogo VOD para ver películas aquí.',
              surface: palette.surface,
              hairline: palette.hairline,
              inkSecondary: palette.inkSecondary,
              inkMuted: palette.inkMuted,
              isMobile: isMobile,
              onTap: onSeeAllMovies,
            ),
          ),
        SizedBox(height: isMobile ? 22 : 28),
      ],
    );
  }
}

class _HomeTopSeriesSection extends ConsumerWidget {
  final bool isMobile;
  final _HomePalette palette;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final VoidCallback onSeeAllSeries;

  const _HomeTopSeriesSection({
    required this.isMobile,
    required this.palette,
    required this.onSelectSeries,
    required this.onSeeAllSeries,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          isLoading: s.isLoadingSeries,
          topSeries: s.seriesHomeData.topSeries,
        ),
      ),
    );
    final topSeries = data.topSeries
        .take(PlatformCapabilities.isAndroidTv ? 12 : 20)
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _HomeSectionHeader(
          title: 'Series en Xtream',
          isMobile: isMobile,
          horizontalPadding: palette.horizontalPad,
          ink: palette.ink,
          inkSecondary: palette.inkSecondary,
          onTapMore: topSeries.isNotEmpty ? onSeeAllSeries : null,
        ),
        if (topSeries.isNotEmpty)
          SizedBox(
            height: isMobile ? 236 : 256,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: palette.horizontalPad),
              itemCount: topSeries.length,
              separatorBuilder: (_, _) => SizedBox(width: isMobile ? 10 : 14),
              itemBuilder: (_, index) => _HomeRankedSeriesCard(
                rank: index + 1,
                series: topSeries[index],
                isMobile: isMobile,
                ink: palette.ink,
                inkSecondary: palette.inkSecondary,
                onTap: () => onSelectSeries(topSeries[index]),
              ),
            ),
          )
        else if (data.isLoading)
          SizedBox(
            height: 112,
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: palette.accent,
              ),
            ),
          )
        else
          Padding(
            padding: EdgeInsets.symmetric(horizontal: palette.horizontalPad),
            child: _HomeEmptyBanner(
              icon: Icons.video_library_outlined,
              text: 'Añade una lista con series para ver las destacadas aquí.',
              surface: palette.surface,
              hairline: palette.hairline,
              inkSecondary: palette.inkSecondary,
              inkMuted: palette.inkMuted,
              isMobile: isMobile,
              onTap: onSeeAllSeries,
            ),
          ),
      ],
    );
  }
}

// ============================================================================
// IMMERSIVE ROTATING HERO CAROUSEL
// ============================================================================

class _HomeHeroCarousel extends StatefulWidget {
  final List<HomeHeroItem> slides;
  final bool isMobile;
  final _HomePalette palette;
  final ValueChanged<SportEvent> onPlaySport;
  final ValueChanged<Channel> onTuneChannel;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final ValueChanged<VodItem> onResumeVod;

  const _HomeHeroCarousel({
    required this.slides,
    required this.isMobile,
    required this.palette,
    required this.onPlaySport,
    required this.onTuneChannel,
    required this.onSelectMovie,
    required this.onSelectSeries,
    required this.onResumeVod,
  });

  @override
  State<_HomeHeroCarousel> createState() => _HomeHeroCarouselState();
}

class _HomeHeroCarouselState extends State<_HomeHeroCarousel> {
  static const Duration _autoRotateInterval = Duration(milliseconds: 7500);

  late final PageController _pageController = PageController();
  int _currentIndex = 0;
  Timer? _autoTimer;
  bool _disableAnimations = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disabled = MediaQuery.disableAnimationsOf(context);
    if (disabled != _disableAnimations || _autoTimer == null) {
      _disableAnimations = disabled;
      _syncAutoRotateTimer();
    }
  }

  @override
  void didUpdateWidget(covariant _HomeHeroCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_currentIndex >= widget.slides.length) {
      final clamped = (widget.slides.length - 1).clamp(0, widget.slides.length);
      _currentIndex = clamped;
      if (_pageController.hasClients) {
        _pageController.jumpToPage(clamped);
      }
    }
    if (oldWidget.slides.length != widget.slides.length) {
      _syncAutoRotateTimer();
    }
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  void _syncAutoRotateTimer() {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (_disableAnimations || widget.slides.length <= 1) return;
    _autoTimer = Timer.periodic(_autoRotateInterval, (_) {
      if (!mounted || widget.slides.length <= 1) return;
      _goToIndex((_currentIndex + 1) % widget.slides.length, fromAuto: true);
    });
  }

  void _goPrev() {
    if (widget.slides.length <= 1) return;
    final next =
        (_currentIndex - 1 + widget.slides.length) % widget.slides.length;
    _goToIndex(next);
  }

  void _goNext() {
    if (widget.slides.length <= 1) return;
    final next = (_currentIndex + 1) % widget.slides.length;
    _goToIndex(next);
  }

  void _goToIndex(int index, {bool fromAuto = false}) {
    if (index < 0 || index >= widget.slides.length) return;
    if (!fromAuto) {
      _syncAutoRotateTimer();
    }
    if (_currentIndex != index) {
      setState(() => _currentIndex = index);
    }
    if (_pageController.hasClients) {
      if (_disableAnimations) {
        _pageController.jumpToPage(index);
      } else {
        unawaited(
          _pageController.animateToPage(
            index,
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    }
  }

  Widget _buildCarouselControls() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _HeroNavArrowButton(
          key: const Key('unified_home_hero_prev'),
          icon: Icons.chevron_left_rounded,
          tooltip: 'Slide anterior',
          isMobile: widget.isMobile,
          palette: widget.palette,
          onTap: _goPrev,
        ),
        const SizedBox(width: 8),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < widget.slides.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              GestureDetector(
                key: Key('unified_home_hero_dot_$i'),
                behavior: HitTestBehavior.opaque,
                onTap: () => _goToIndex(i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: AnimatedContainer(
                    duration: AppMotion.duration(
                      context,
                      const Duration(milliseconds: 220),
                    ),
                    curve: Curves.easeOutCubic,
                    width: i == _currentIndex ? 20 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i == _currentIndex
                          ? widget.palette.accent
                          : widget.palette.ink.withValues(alpha: 0.34),
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(width: 8),
        _HeroNavArrowButton(
          key: const Key('unified_home_hero_next'),
          icon: Icons.chevron_right_rounded,
          tooltip: 'Siguiente slide',
          isMobile: widget.isMobile,
          palette: widget.palette,
          onTap: _goNext,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final heroHeight = widget.isMobile ? 296.0 : 362.0;
    final hasMultiple = widget.slides.length > 1;
    final nowLocal = DateTime.now();

    final pager = PageView.builder(
      key: const Key('unified_home_hero_pager'),
      controller: _pageController,
      allowImplicitScrolling: false,
      physics: hasMultiple && widget.isMobile
          ? const PageScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      itemCount: widget.slides.length,
      onPageChanged: (idx) {
        if (_currentIndex != idx) {
          setState(() => _currentIndex = idx);
        }
        _syncAutoRotateTimer();
      },
      itemBuilder: (context, idx) => _HomeHeroSlide(
        item: widget.slides[idx],
        isActive: idx == _currentIndex,
        hasMultipleSlides: hasMultiple,
        isMobile: widget.isMobile,
        nowLocal: nowLocal,
        palette: widget.palette,
        onPrevSlide: hasMultiple ? _goPrev : null,
        onNextSlide: hasMultiple ? _goNext : null,
        onPlaySport: widget.onPlaySport,
        onTuneChannel: widget.onTuneChannel,
        onSelectMovie: widget.onSelectMovie,
        onSelectSeries: widget.onSelectSeries,
        onResumeVod: widget.onResumeVod,
      ),
    );

    if (widget.isMobile) {
      // On mobile, place carousel arrows + indicators in a dedicated row
      // directly below the Hero so dual-CTA slides never collide with controls.
      return RepaintBoundary(
        child: Column(
          key: const Key('unified_home_hero'),
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: heroHeight,
              width: double.infinity,
              child: pager,
            ),
            if (hasMultiple)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Center(child: _buildCarouselControls()),
              ),
          ],
        ),
      );
    }

    return RepaintBoundary(
      child: SizedBox(
        key: const Key('unified_home_hero'),
        height: heroHeight,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            pager,
            if (hasMultiple)
              Positioned(
                right: 32,
                bottom: 14,
                child: _buildCarouselControls(),
              ),
          ],
        ),
      ),
    );
  }
}

class _HeroNavArrowButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool isMobile;
  final _HomePalette palette;
  final VoidCallback onTap;

  const _HeroNavArrowButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.isMobile,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final dim = isMobile ? 30.0 : 34.0;

    Widget buildBtn(bool highlighted, bool focused) => AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 120),
          ),
          width: dim,
          height: dim,
          decoration: BoxDecoration(
            color: focused
                ? AppColors.surfaceLift
                : palette.canvas.withValues(alpha: highlighted ? 0.88 : 0.72),
            shape: BoxShape.circle,
            border: Border.all(
              color: focused ? AppColors.focusRing : palette.hairlineStrong,
              width: focused ? 1.8 : 1.0,
            ),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: isMobile ? 18 : 20, color: palette.ink),
        );

    return Tooltip(
      message: tooltip,
      child: isMobile
          ? Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onTap,
                customBorder: const CircleBorder(),
                child: buildBtn(false, false),
              ),
            )
          : TvFocusable(
              onTap: onTap,
              builder: (_, highlighted, focused) =>
                  buildBtn(highlighted, focused),
            ),
    );
  }
}

class _HomeHeroSlide extends StatelessWidget {
  final HomeHeroItem item;
  final bool isActive;
  final bool hasMultipleSlides;
  final bool isMobile;
  final DateTime nowLocal;
  final _HomePalette palette;
  final VoidCallback? onPrevSlide;
  final VoidCallback? onNextSlide;
  final ValueChanged<SportEvent> onPlaySport;
  final ValueChanged<Channel> onTuneChannel;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final ValueChanged<VodItem> onResumeVod;

  const _HomeHeroSlide({
    required this.item,
    required this.isActive,
    required this.hasMultipleSlides,
    required this.isMobile,
    required this.nowLocal,
    required this.palette,
    required this.onPrevSlide,
    required this.onNextSlide,
    required this.onPlaySport,
    required this.onTuneChannel,
    required this.onSelectMovie,
    required this.onSelectSeries,
    required this.onResumeVod,
  });

  @override
  Widget build(BuildContext context) {
    return switch (item) {
      LiveSportHeroItem(:final event) => _buildSportHero(context, event),
      LiveTvMovieHeroItem(:final movie) => _buildLiveMovieHero(context, movie),
      ContinueWatchingHeroItem(:final item) =>
        _buildVodHero(context, item, isContinue: true),
      FeaturedVodHeroItem(:final movie) =>
        _buildVodHero(context, movie, isContinue: false),
      FeaturedSeriesHeroItem(:final series) =>
        _buildSeriesHero(context, series),
    };
  }

  Widget _buildCategoryBadge({
    required String label,
    bool isLive = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isLive
            ? AppColors.onAirRed
            : palette.canvas.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(AppRadii.xs),
        border: isLive ? null : Border.all(color: palette.hairlineStrong),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: AppFonts.sans,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          fontFeatures: const [FontFeature.tabularFigures()],
          color: isLive ? palette.canvas : palette.accent,
        ),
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
            right: palette.surface,
          );
    final compLogo = resolveCompetitionLogoUrl(event);
    final headline = event.hasMatchup
        ? '${event.homeTeam} vs ${event.awayTeam}'
        : parseEventPassTitle(event.title).headline;
    final channelGroup = event.hasChannels ? event.matchedChannels.first : null;
    final channelLabel = channelGroup != null
        ? sanitizeSportChannelName(channelGroup.displayName)
        : null;
    final variantCount = event.allChannelVariants.length;
    final detail = event.statusDetail?.trim();
    final hasClock = detail != null &&
        detail.isNotEmpty &&
        detail.toLowerCase() != 'en directo';
    final officialLine = formatOfficialBroadcastLine(event);

    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                colors.left.withValues(alpha: 0.85),
                colors.right.withValues(alpha: 0.72),
                palette.canvas,
              ],
              stops: const [0.0, 0.56, 1.0],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                palette.canvas.withValues(alpha: 0.16),
                palette.canvas.withValues(alpha: 0.55),
                palette.canvas.withValues(alpha: 0.94),
                palette.canvas,
              ],
              stops: const [0.0, 0.45, 0.84, 1.0],
            ),
          ),
        ),
        Positioned(
          top: isMobile ? 18 : 26,
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : 32,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _buildCategoryBadge(
                label: hasClock
                    ? 'DEPORTE EN DIRECTO · $detail'
                    : 'DEPORTE EN DIRECTO',
                isLive: event.isLive,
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
                    color: palette.ink.withValues(alpha: 0.9),
                  ),
                ),
              ),
            ],
          ),
        ),
        Positioned(
          top: isMobile ? 60 : 82,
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
                          color: palette.ink,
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
                    accentColor: palette.ink,
                    size: isMobile ? 52 : 64,
                    withWell: false,
                    isMobile: isMobile,
                  ),
                ),
        ),
        Positioned(
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : (hasMultipleSlides ? 210 : 32),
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
                  color: palette.ink,
                  height: 1.15,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 6),
              if (channelLabel != null && channelLabel.isNotEmpty)
                Row(
                  children: [
                    Icon(Icons.live_tv_rounded, size: 14, color: palette.accent),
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
                          color: palette.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    Icon(Icons.tv_rounded, size: 14, color: palette.accent),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        officialLine != null
                            ? 'Sin canal en tu EPG · $officialLine'
                            : 'Sin canal en tu EPG',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: palette.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 14),
              Row(
                children: [
                  _HeroActionButton(
                    key: isActive
                        ? const Key('unified_home_hero_primary_cta')
                        : null,
                    icon: event.hasChannels
                        ? Icons.play_arrow_rounded
                        : Icons.tv_rounded,
                    label: event.hasChannels
                        ? (variantCount > 1
                            ? 'Ver ahora ($variantCount)'
                            : 'Ver ahora')
                        : 'Dónde verlo',
                    primary: true,
                    isMobile: isMobile,
                    palette: palette,
                    onArrowLeft: onPrevSlide,
                    onArrowRight: onNextSlide,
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
    final hasXtream = movie.matchedVodMovie != null;

    return Stack(
      fit: StackFit.expand,
      children: [
        _HeroBackdropLayer(
          imageUrl: artUrl,
          canvas: palette.canvas,
          surface: palette.surface,
        ),
        _HeroDirectionalScrim(canvas: palette.canvas, isMobile: isMobile),
        Positioned(
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : (hasMultipleSlides ? 210 : 32),
          bottom: 12,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isMobile ? double.infinity : 640,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildCategoryBadge(label: 'CINE EN TV', isLive: false),
                    const SizedBox(width: 8),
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
                          color: palette.ink,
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
                    color: palette.ink,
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
                        valueColor: AlwaysStoppedAnimation(palette.accent),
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
                      key: isActive
                          ? const Key('unified_home_hero_primary_cta')
                          : null,
                      icon: Icons.live_tv_rounded,
                      label: 'Sintonizar ahora',
                      primary: true,
                      isMobile: isMobile,
                      palette: palette,
                      onArrowLeft: onPrevSlide,
                      onArrowRight: hasXtream ? null : onNextSlide,
                      onTap: () => onTuneChannel(movie.channel),
                    ),
                    if (hasXtream)
                      _HeroActionButton(
                        key: isActive
                            ? const Key('unified_home_hero_xtream_cta')
                            : null,
                        icon: Icons.movie_outlined,
                        label: 'Ver en Xtream',
                        primary: false,
                        isMobile: isMobile,
                        palette: palette,
                        onArrowLeft: null,
                        onArrowRight: onNextSlide,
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
          canvas: palette.canvas,
          surface: palette.surface,
        ),
        _HeroDirectionalScrim(canvas: palette.canvas, isMobile: isMobile),
        Positioned(
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : (hasMultipleSlides ? 210 : 32),
          bottom: 12,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isMobile ? double.infinity : 640,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildCategoryBadge(
                  label: isContinue ? 'SEGUIR VIENDO' : 'PELÍCULA',
                ),
                const SizedBox(height: 8),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: isMobile ? 22 : 30,
                    fontWeight: FontWeight.w700,
                    color: palette.ink,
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
                      color: palette.inkSecondary,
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
                        valueColor: AlwaysStoppedAnimation(palette.accent),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                _HeroActionButton(
                  key: isActive
                      ? const Key('unified_home_hero_primary_cta')
                      : null,
                  icon: isContinue
                      ? Icons.play_arrow_rounded
                      : Icons.info_outline_rounded,
                  label: isContinue ? 'Continuar' : 'Ver ficha',
                  primary: true,
                  isMobile: isMobile,
                  palette: palette,
                  onArrowLeft: onPrevSlide,
                  onArrowRight: onNextSlide,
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

  Widget _buildSeriesHero(BuildContext context, SeriesSummary series) {
    final artUrl = (series.backdropUrl?.trim().isNotEmpty ?? false)
        ? series.backdropUrl
        : series.posterUrl;
    final subtitleParts = <String>[
      if (series.year != null) '${series.year}',
      if (series.canonicalGenre.isNotEmpty && series.canonicalGenre != 'Otros')
        series.canonicalGenre,
      if (series.seasonCount > 0)
        series.seasonCount == 1
            ? '1 temporada'
            : '${series.seasonCount} temporadas',
      if (series.platform.isNotEmpty && series.platform != 'Otros')
        series.platform,
    ];

    return Stack(
      fit: StackFit.expand,
      children: [
        _HeroBackdropLayer(
          imageUrl: artUrl,
          canvas: palette.canvas,
          surface: palette.surface,
        ),
        _HeroDirectionalScrim(canvas: palette.canvas, isMobile: isMobile),
        Positioned(
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : (hasMultipleSlides ? 210 : 32),
          bottom: 12,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isMobile ? double.infinity : 640,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildCategoryBadge(label: 'SERIE'),
                const SizedBox(height: 8),
                Text(
                  series.seriesName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: isMobile ? 22 : 30,
                    fontWeight: FontWeight.w700,
                    color: palette.ink,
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
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: palette.inkSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                _HeroActionButton(
                  key: isActive
                      ? const Key('unified_home_hero_primary_cta')
                      : null,
                  icon: Icons.video_library_rounded,
                  label: 'Ver serie',
                  primary: true,
                  isMobile: isMobile,
                  palette: palette,
                  onArrowLeft: onPrevSlide,
                  onArrowRight: onNextSlide,
                  onTap: () => onSelectSeries(series),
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
    final screenW = MediaQuery.sizeOf(context).width;
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final memW = PlatformCapabilities.isAndroidTv
        ? (screenW * dpr).round().clamp(720, 1280)
        : (screenW * dpr).round().clamp(960, 1920);
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      alignment: const Alignment(0, -0.2),
      memCacheWidth: memW,
      filterQuality: FilterQuality.medium,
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
  final _HomePalette palette;
  final VoidCallback? onArrowLeft;
  final VoidCallback? onArrowRight;
  final VoidCallback onTap;

  const _HeroActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.primary,
    required this.isMobile,
    required this.palette,
    this.onArrowLeft,
    this.onArrowRight,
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
                ? (focused ? palette.accent : palette.ink)
                : (focused
                    ? AppColors.surfaceLift
                    : palette.surface.withValues(alpha: 0.86)),
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(
              color: focused
                  ? (primary ? AppColors.focusRing : palette.accent)
                  : (primary ? Colors.transparent : palette.hairlineStrong),
              width: focused ? 2.0 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: primary ? palette.canvas : palette.ink,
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
                  color: primary ? palette.canvas : palette.ink,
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

    final focusable = TvFocusable(
      onTap: onTap,
      builder: (_, highlighted, focused) => buildChild(highlighted, focused),
    );

    if (onArrowLeft == null && onArrowRight == null) {
      return focusable;
    }

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
            onArrowLeft != null) {
          onArrowLeft!();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
            onArrowRight != null) {
          onArrowRight!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: focusable,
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
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final cacheW = PlatformCapabilities.isAndroidTv
        ? (cardW * dpr).round().clamp(160, 260)
        : (cardW * dpr).round().clamp(180, 480);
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
                ),
                foregroundDecoration: focused
                    ? BoxDecoration(
                        borderRadius: BorderRadius.circular(AppRadii.lg),
                        border: Border.all(
                          color: AppColors.focusRing,
                          width: 2,
                        ),
                      )
                    : null,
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
                      cacheWidth: cacheW,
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
  final Color accent;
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
    required this.accent,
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
    final officialLine =
        !event.hasChannels ? formatOfficialBroadcastLine(event) : null;
    final variantCount = event.allChannelVariants.length;

    Widget buildCard(bool focused) {
      final borderRadius = BorderRadius.circular(AppRadii.xl);
      return RepaintBoundary(
        child: Container(
          width: cardW,
          decoration: BoxDecoration(
            color: surface,
            borderRadius: borderRadius,
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: borderRadius,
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
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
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
                        if (officialLine != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            officialLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: accent,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
    }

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
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final memW = PlatformCapabilities.isAndroidTv
        ? (cardW * dpr).round().clamp(360, 520)
        : (cardW * dpr).round().clamp(400, 640);
    final artUrl = movie.preferredLandscapeArt;
    final status = movie.statusLabel(nowLocal);
    final progress = movie.progressAt(nowLocal);

    Widget buildCard(bool focused) {
      final borderRadius = BorderRadius.circular(AppRadii.xl);
      return RepaintBoundary(
        child: Container(
          width: cardW,
          decoration: BoxDecoration(
            color: surface,
            borderRadius: borderRadius,
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: borderRadius,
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
                    alignment: movie.hasBackdrop
                        ? Alignment.center
                        : const Alignment(0, -0.2),
                    memCacheWidth: memW,
                    filterQuality: FilterQuality.medium,
                    fadeInDuration: Duration.zero,
                    placeholder: (_, _) => ColoredBox(color: surfaceRaised),
                    errorWidget: (_, _, _) => _LiveMovieEditorialFallback(
                      surface: surface,
                      surfaceRaised: surfaceRaised,
                    ),
                  )
                else
                  _LiveMovieEditorialFallback(
                    surface: surface,
                    surfaceRaised: surfaceRaised,
                  ),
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
    }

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
  final Color canvas;
  final Color hairlineStrong;
  final Color ink;
  final Color inkSecondary;
  final Color accent;
  final VoidCallback onTap;

  const _HomeLiveChannelCard({
    super.key,
    required this.channel,
    required this.program,
    required this.nowLocal,
    required this.isPlaying,
    required this.isMobile,
    required this.canvas,
    required this.hairlineStrong,
    required this.ink,
    required this.inkSecondary,
    required this.accent,
    required this.onTap,
  });

  static const List<(Color, Color)> _fallbackPalettes = [
    (AppColors.liveCardNeutralA, AppColors.liveCardNeutralB),
    (AppColors.liveCardNewsA, AppColors.liveCardNewsB),
    (AppColors.liveCardCinemaA, AppColors.liveCardCinemaB),
    (AppColors.liveCardSportsBlueA, AppColors.liveCardSportsBlueB),
    (AppColors.liveCardFootballA, AppColors.liveCardFootballB),
    (AppColors.liveCardKidsA, AppColors.liveCardKidsB),
  ];

  static (Color, Color) _resolveThemeGradient(Channel channel) {
    final text = ChannelNameNormalizer.foldForSearch(
      '${channel.groupName} ${channel.name}',
    );
    if (text.contains('laliga') ||
        text.contains('la liga') ||
        text.contains('futbol') ||
        text.contains('campeones') ||
        text.contains('champions') ||
        text.contains('premier') ||
        text.contains('bundesliga') ||
        text.contains('serie a') ||
        text.contains('soccer') ||
        text.contains('gol ')) {
      return (AppColors.liveCardFootballA, AppColors.liveCardFootballB);
    }
    if (text.contains('dazn') ||
        text.contains('motogp') ||
        text.contains('formula') ||
        text.contains(' f1') ||
        text.contains('motor') ||
        text.contains('vamos') ||
        text.contains('padel')) {
      return (AppColors.liveCardSportsAmberA, AppColors.liveCardSportsAmberB);
    }
    if (text.contains('nfl') ||
        text.contains('nba') ||
        text.contains('mlb') ||
        text.contains('nhl') ||
        text.contains('espn') ||
        text.contains('ufc') ||
        text.contains('mma') ||
        text.contains('tenis') ||
        text.contains('tennis') ||
        text.contains('eurosport') ||
        text.contains('teledeporte') ||
        text.contains('tdp') ||
        text.contains('basket') ||
        text.contains('baloncesto') ||
        text.contains('deport') ||
        text.contains('sport')) {
      return (AppColors.liveCardSportsBlueA, AppColors.liveCardSportsBlueB);
    }
    if (text.contains('cine') ||
        text.contains('movie') ||
        text.contains('pelicula') ||
        text.contains('estrenos') ||
        text.contains('series') ||
        text.contains('hbo') ||
        text.contains('axn') ||
        text.contains('warner') ||
        text.contains('tnt') ||
        text.contains('amc') ||
        text.contains('hollywood') ||
        text.contains('tcm') ||
        text.contains('syfy') ||
        text.contains('drama') ||
        text.contains('comedia') ||
        text.contains('accion')) {
      return (AppColors.liveCardCinemaA, AppColors.liveCardCinemaB);
    }
    if (text.contains('noticia') ||
        text.contains('news') ||
        text.contains('24h') ||
        text.contains('cnn') ||
        text.contains('bbc') ||
        text.contains('euronews') ||
        text.contains('info') ||
        text.contains('actualidad')) {
      return (AppColors.liveCardNewsA, AppColors.liveCardNewsB);
    }
    if (text.contains('infantil') ||
        text.contains('kids') ||
        text.contains('disney') ||
        text.contains('nick') ||
        text.contains('cartoon') ||
        text.contains('clan') ||
        text.contains('boing') ||
        text.contains('docu') ||
        text.contains('discovery') ||
        text.contains('natgeo') ||
        text.contains('historia') ||
        text.contains('odisea') ||
        text.contains('cocina')) {
      return (AppColors.liveCardKidsA, AppColors.liveCardKidsB);
    }
    final seed = channel.normalizedName.isNotEmpty
        ? channel.normalizedName
        : channel.name;
    var hash = 0;
    for (final unit in seed.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return _fallbackPalettes[hash % _fallbackPalettes.length];
  }

  static String _formatRemainingLabel(EpgProgram program, DateTime nowLocal) {
    final remMs = program.endUtcMs - nowLocal.toUtc().millisecondsSinceEpoch;
    final remMin = (remMs / 60000).ceil().clamp(1, 360);
    if (remMin >= 60) {
      final h = remMin ~/ 60;
      final m = remMin % 60;
      return m == 0 ? 'Queda ${h}h' : 'Quedan ${h}h ${m}m';
    }
    return 'Quedan $remMin min';
  }

  static String _watermarkInitials(String cleanName) {
    final tokens = cleanName
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    if (tokens.isEmpty) return 'TV';
    if (tokens.length == 1) {
      final t = tokens.first;
      return (t.length <= 3 ? t : t.substring(0, 3)).toUpperCase();
    }
    final sb = StringBuffer();
    for (final t in tokens.take(3)) {
      sb.write(t[0]);
    }
    return sb.toString().toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final cardW = isMobile ? 176.0 : 212.0;
    final hasLive = program != null && program!.isLiveAt(nowLocal);
    final progress = hasLive ? program!.progressAt(nowLocal) : 0.0;
    final displayName = ChannelNameNormalizer.stripQualityForDisplay(
      channel.name,
    );
    final qualityBadge = ChannelNameNormalizer.extractBadgeFromName(
      channel.name,
    );
    final (gradA, gradB) = _resolveThemeGradient(channel);
    final logoUrl = channel.logoUrl?.trim();
    final hasLogo = logoUrl != null && logoUrl.isNotEmpty;
    final padH = isMobile ? 10.0 : 12.0;
    final padV = isMobile ? 10.0 : 11.0;

    Widget buildWatermarkFallback() => Align(
          alignment: Alignment.centerRight,
          child: Text(
            _watermarkInitials(displayName),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: TextStyle(
              fontFamily: AppFonts.display,
              fontSize: isMobile ? 32 : 36,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
              color: ink,
            ),
          ),
        );

    Widget buildCard(bool focused) {
      final borderRadius = BorderRadius.circular(AppRadii.lg);
      return RepaintBoundary(
        child: Container(
          width: cardW,
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [gradA, gradB],
            ),
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: borderRadius,
            border: Border.all(
              color: focused
                  ? AppColors.focusRing
                  : (isPlaying
                      ? accent.withValues(alpha: 0.7)
                      : hairlineStrong),
              width: focused ? 2.0 : 1.0,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Subtle bottom scrim to keep text crisp over thematic tint.
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      canvas.withValues(alpha: 0.42),
                      canvas.withValues(alpha: 0.86),
                    ],
                    stops: const [0.0, 0.52, 1.0],
                  ),
                ),
              ),
              // Subtle right-side watermark logo (no mini-logo at top-left).
              Positioned(
                right: 6,
                top: isMobile ? 24 : 26,
                width: isMobile ? 74 : 88,
                height: isMobile ? 54 : 62,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: 0.16,
                    child: hasLogo
                        ? CachedNetworkImage(
                            imageUrl: logoUrl,
                            fit: BoxFit.contain,
                            alignment: Alignment.centerRight,
                            memCacheWidth: 160,
                            memCacheHeight: 120,
                            maxWidthDiskCache: 160,
                            filterQuality: FilterQuality.low,
                            fadeInDuration: Duration.zero,
                            fadeOutDuration: Duration.zero,
                            placeholder: (_, _) => const SizedBox.shrink(),
                            errorWidget: (_, _, _) => buildWatermarkFallback(),
                          )
                        : buildWatermarkFallback(),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: padH,
                  vertical: padV,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: canvas.withValues(alpha: 0.68),
                            borderRadius: BorderRadius.circular(AppRadii.sm),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                margin: const EdgeInsets.only(right: 5),
                                decoration: const BoxDecoration(
                                  color: AppColors.onAirRed,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              Text(
                                'DIRECTO',
                                style: TextStyle(
                                  fontFamily: AppFonts.sans,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.4,
                                  color: ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        if (qualityBadge != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: canvas.withValues(alpha: 0.68),
                              borderRadius: BorderRadius.circular(AppRadii.sm),
                            ),
                            child: Text(
                              qualityBadge,
                              style: TextStyle(
                                fontFamily: AppFonts.sans,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.3,
                                color: ink,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: isMobile ? 14 : 15,
                        fontWeight: FontWeight.w700,
                        color: isPlaying ? accent : ink,
                      ),
                    ),
                    const SizedBox(height: 2),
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
                    if (hasLive) ...[
                      const SizedBox(height: 3),
                      Text(
                        _formatRemainingLabel(program!, nowLocal),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: accent,
                        ),
                      ),
                    ],
                    const SizedBox(height: 7),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      child: LinearProgressIndicator(
                        value: hasLive ? progress : 0.0,
                        minHeight: 3,
                        backgroundColor: Colors.white.withValues(alpha: 0.16),
                        valueColor: AlwaysStoppedAnimation(accent),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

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
    final posterW = width - 16;
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final cacheW = PlatformCapabilities.isAndroidTv
        ? (posterW * dpr).round().clamp(120, 180)
        : (posterW * dpr).round().clamp(140, 320);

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
                        ),
                        foregroundDecoration: focused
                            ? BoxDecoration(
                                borderRadius:
                                    BorderRadius.circular(AppRadii.lg),
                                border: Border.all(
                                  color: AppColors.focusRing,
                                  width: 2,
                                ),
                              )
                            : null,
                        clipBehavior: Clip.antiAlias,
                        child: MobileMediaImage(
                          imageUrl: movie.posterUrl,
                          fallbackTitle: movie.cleanTitle,
                          width: posterW,
                          height: imgH,
                          borderRadius: AppRadii.md,
                          cacheWidth: cacheW,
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
    final posterW = width - 16;
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final cacheW = PlatformCapabilities.isAndroidTv
        ? (posterW * dpr).round().clamp(120, 180)
        : (posterW * dpr).round().clamp(140, 320);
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
                        ),
                        foregroundDecoration: focused
                            ? BoxDecoration(
                                borderRadius:
                                    BorderRadius.circular(AppRadii.lg),
                                border: Border.all(
                                  color: AppColors.focusRing,
                                  width: 2,
                                ),
                              )
                            : null,
                        clipBehavior: Clip.antiAlias,
                        child: MobileMediaImage(
                          imageUrl: artUrl,
                          fallbackTitle: series.seriesName,
                          width: posterW,
                          height: imgH,
                          borderRadius: AppRadii.md,
                          cacheWidth: cacheW,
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
