import 'dart:async';
import 'dart:ui' show lerpDouble;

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
import '../../data/services/vod_taxonomy.dart';
import '../../player/iptv_player_controller.dart';
import '../mobile/mobile_theme.dart';
import '../sports/sports_provider.dart';
import '../sports/sports_tab_view.dart';
import '../sports/widgets/sports_visual_widgets.dart';
import '../vod/vod_detail_logic.dart';
import '../vod/widgets/vod_detail_widgets.dart';
import '../vod/widgets/vod_nuvio_shelves.dart';
import '../vod/widgets/vod_poster_card.dart';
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

/// Focus & scroll control handle for [UnifiedHomeView] (mirrors
/// [VodCatalogFocusHandle]) so [PlayerScreen] can deterministically land focus
/// on the active Hero CTA and scroll back to top (`0.0`).
class HomeFocusHandle {
  bool Function()? _focusHero;
  VoidCallback? _scrollToTop;

  bool focusHero() => _focusHero?.call() ?? false;
  void scrollToTop() => _scrollToTop?.call();
}

/// Unified Live-First Home view ("En Emisión") shared across Android Mobile,
/// Windows Desktop, and Android TV. Uses lazy slivers with section-isolated
/// Riverpod subscriptions and a rotating canvas-blended Hero carousel.
class UnifiedHomeView extends ConsumerStatefulWidget {
  final bool isMobile;
  final bool autoLoad;
  final double topOverlayInset;
  final HomeFocusHandle? focusHandle;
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
    this.topOverlayInset = 0.0,
    this.focusHandle,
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
  final ScrollController _scrollCtrl = ScrollController();
  final FocusNode _continueWatchingSectionNode = FocusNode(
    debugLabel: 'HomeContinueWatchingSection',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final FocusNode _sportsSectionNode = FocusNode(
    debugLabel: 'HomeSportsSection',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final FocusNode _liveMoviesSectionNode = FocusNode(
    debugLabel: 'HomeLiveMoviesSection',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final FocusNode _liveChannelsSectionNode = FocusNode(
    debugLabel: 'HomeLiveChannelsSection',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final FocusNode _latestQualitySectionNode = FocusNode(
    debugLabel: 'HomeLatestQualitySection',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final FocusNode _topMoviesSectionNode = FocusNode(
    debugLabel: 'HomeTopMoviesSection',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final FocusNode _topSeriesSectionNode = FocusNode(
    debugLabel: 'HomeTopSeriesSection',
    canRequestFocus: false,
    skipTraversal: true,
  );
  late final List<FocusNode> _belowHeroSectionNodes = [
    _continueWatchingSectionNode,
    _sportsSectionNode,
    _liveMoviesSectionNode,
    _liveChannelsSectionNode,
    _latestQualitySectionNode,
    _topMoviesSectionNode,
    _topSeriesSectionNode,
  ];
  bool Function()? _focusHeroCta;
  Timer? _deferredLiveMoviesTimer;

  void _attachFocusHandle(HomeFocusHandle? handle) {
    if (handle == null) return;
    handle._focusHero = _focusHero;
    handle._scrollToTop = _scrollToTop;
  }

  void _detachFocusHandle(HomeFocusHandle? handle) {
    if (handle == null) return;
    if (handle._focusHero == _focusHero) handle._focusHero = null;
    if (handle._scrollToTop == _scrollToTop) handle._scrollToTop = null;
  }

  void _scrollToTop() {
    if (!_scrollCtrl.hasClients || _scrollCtrl.offset <= 0.5) return;
    final disableAnim = mounted && MediaQuery.disableAnimationsOf(context);
    if (disableAnim) {
      _scrollCtrl.jumpTo(0.0);
    } else {
      unawaited(
        _scrollCtrl.animateTo(
          0.0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void _handleFocusHeader() {
    _scrollToTop();
    widget.onFocusHeader?.call();
  }

  List<FocusNode> _visibleFocusablesIn(FocusNode container) {
    return container.descendants
        .where(
          (n) =>
              n is! FocusScopeNode &&
              n.canRequestFocus &&
              !n.skipTraversal &&
              n.context != null &&
              n.rect.width > 0 &&
              n.rect.height > 0,
        )
        .toList();
  }

  bool _focusFirstItemInSection(FocusNode sectionNode) {
    final visible = _visibleFocusablesIn(sectionNode);
    if (visible.isEmpty) return false;
    // Prefer leftmost rail card over top-right "Ver todo" header action.
    visible.sort((a, b) {
      final dx = a.rect.left - b.rect.left;
      if (dx.abs() > 16.0) return dx < 0 ? -1 : 1;
      return a.rect.top.compareTo(b.rect.top);
    });
    visible.first.requestFocus();
    return true;
  }

  bool _focusFirstBelowHero() {
    for (final sectionNode in _belowHeroSectionNodes) {
      if (_focusFirstItemInSection(sectionNode)) {
        return true;
      }
    }
    return false;
  }

  bool _isFirstVisibleBelowHeroSection(FocusNode targetSection) {
    for (final sectionNode in _belowHeroSectionNodes) {
      if (sectionNode == targetSection) return true;
      if (_visibleFocusablesIn(sectionNode).isNotEmpty) {
        return false;
      }
    }
    return false;
  }

  bool _focusHero() {
    _scrollToTop();
    if (_focusHeroCta?.call() == true) {
      return true;
    }
    return _focusFirstBelowHero();
  }

  Widget _wrapBelowHeroSection(FocusNode sectionNode, Widget child) {
    if (widget.isMobile) return child;
    return Focus(
      focusNode: sectionNode,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowUp &&
            _isFirstVisibleBelowHeroSection(sectionNode)) {
          _scrollToTop();
          if (_focusHeroCta?.call() == true) {
            return KeyEventResult.handled;
          }
          widget.onFocusHeader?.call();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: child,
    );
  }

  @override
  void initState() {
    super.initState();
    _attachFocusHandle(widget.focusHandle);
    if (widget.autoLoad) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final ctrl = ref.read(kromaControllerProvider.notifier);
        final nowUtc = DateTime.now().toUtc();

        final sportsNotifier = ref.read(sportsScheduleProvider.notifier);
        if (!sportsNotifier.hasFreshData(fullWeek: false)) {
          final sportsState = ref.read(sportsScheduleProvider);
          final sportsFresh = !sportsState.isLoading &&
              sportsState.lastUpdatedUtc != null &&
              nowUtc.difference(sportsState.lastUpdatedUtc!) <
                  const Duration(minutes: 3);
          if (!sportsFresh) {
            unawaited(sportsNotifier.ensureLoaded(fullWeek: false));
          }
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
  void didUpdateWidget(covariant UnifiedHomeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusHandle != widget.focusHandle) {
      _detachFocusHandle(oldWidget.focusHandle);
      _attachFocusHandle(widget.focusHandle);
    }
  }

  @override
  void dispose() {
    _detachFocusHandle(widget.focusHandle);
    _deferredLiveMoviesTimer?.cancel();
    _scrollCtrl.dispose();
    for (final node in _belowHeroSectionNodes) {
      node.dispose();
    }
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
      controller: _scrollCtrl,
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
            topOverlayInset: widget.topOverlayInset,
            palette: palette,
            onFocusHeader: _handleFocusHeader,
            onMoveDown: _focusFirstBelowHero,
            onHeroFocused: _scrollToTop,
            onRegisterFocusHero: (fn) => _focusHeroCta = fn,
            onPlaySport: _handleSportAction,
            onTuneChannel: widget.onPlayChannel,
            onSelectMovie: widget.onSelectMovie,
            onSelectSeries: widget.onSelectSeries,
            onResumeVod: widget.onResumeVod,
          ),
        ),

        // 1. Seguir viendo (isolated rebuilds)
        SliverToBoxAdapter(
          child: _wrapBelowHeroSection(
            _continueWatchingSectionNode,
            _HomeContinueWatchingSection(
              isMobile: widget.isMobile,
              autoLoad: widget.autoLoad,
              palette: palette,
              onResumeVod: widget.onResumeVod,
              onSelectMovie: widget.onSelectMovie,
              onSelectSeries: widget.onSelectSeries,
            ),
          ),
        ),

        // 2. Deportes en directo y hoy (isolated rebuilds)
        SliverToBoxAdapter(
          child: _wrapBelowHeroSection(
            _sportsSectionNode,
            _HomeSportsSection(
              isMobile: widget.isMobile,
              palette: palette,
              onPlaySport: _handleSportAction,
              onSeeAllSports: widget.onSeeAllSports,
            ),
          ),
        ),

        // 3. Películas ahora en tus canales TV (isolated rebuilds)
        SliverToBoxAdapter(
          child: _wrapBelowHeroSection(
            _liveMoviesSectionNode,
            _HomeLiveMoviesSection(
              isMobile: widget.isMobile,
              palette: palette,
              onPlayChannel: widget.onPlayChannel,
              onSeeAllTv: widget.onSeeAllTv,
            ),
          ),
        ),

        // 4. Tus canales en directo — deduplicados por orden de grupos IPTV
        SliverToBoxAdapter(
          child: _wrapBelowHeroSection(
            _liveChannelsSectionNode,
            _HomeLiveChannelsSection(
              isMobile: widget.isMobile,
              palette: palette,
              onPlayChannel: widget.onPlayChannel,
              onSeeAllTv: widget.onSeeAllTv,
            ),
          ),
        ),

        // 5. Últimas novedades curadas (películas + series de calidad)
        SliverToBoxAdapter(
          child: _wrapBelowHeroSection(
            _latestQualitySectionNode,
            _HomeLatestQualitySection(
              isMobile: widget.isMobile,
              autoLoad: widget.autoLoad,
              palette: palette,
              onSelectMovie: widget.onSelectMovie,
              onSelectSeries: widget.onSelectSeries,
              onSeeAllMovies: widget.onSeeAllMovies,
            ),
          ),
        ),

        // 6. Películas en Xtream (isolated rebuilds)
        SliverToBoxAdapter(
          child: _wrapBelowHeroSection(
            _topMoviesSectionNode,
            _HomeTopMoviesSection(
              isMobile: widget.isMobile,
              autoLoad: widget.autoLoad,
              palette: palette,
              onSelectMovie: widget.onSelectMovie,
              onSeeAllMovies: widget.onSeeAllMovies,
            ),
          ),
        ),

        // 7. Series en Xtream (isolated rebuilds)
        SliverToBoxAdapter(
          child: _wrapBelowHeroSection(
            _topSeriesSectionNode,
            _HomeTopSeriesSection(
              isMobile: widget.isMobile,
              autoLoad: widget.autoLoad,
              palette: palette,
              onSelectSeries: widget.onSelectSeries,
              onSeeAllSeries: widget.onSeeAllSeries,
            ),
          ),
        ),

        SliverToBoxAdapter(
          child: SizedBox(
            height: widget.isMobile
                ? 28 + MediaQuery.paddingOf(context).bottom
                : 40,
          ),
        ),
      ],
    );

    if (widget.isMobile) {
      return RefreshIndicator(
        color: MobileColors.accent,
        backgroundColor: MobileColors.surfaceRaised,
        edgeOffset: widget.topOverlayInset,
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
  final double topOverlayInset;
  final _HomePalette palette;
  final VoidCallback? onFocusHeader;
  final bool Function()? onMoveDown;
  final VoidCallback? onHeroFocused;
  final ValueChanged<bool Function()?>? onRegisterFocusHero;
  final ValueChanged<SportEvent> onPlaySport;
  final ValueChanged<Channel> onTuneChannel;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final ValueChanged<VodItem> onResumeVod;

  const _HomeHeroSection({
    required this.isMobile,
    this.topOverlayInset = 0.0,
    required this.palette,
    required this.onFocusHeader,
    this.onMoveDown,
    this.onHeroFocused,
    this.onRegisterFocusHero,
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
      onRegisterFocusHero?.call(null);
      return SizedBox(height: topOverlayInset + (isMobile ? 8 : 16));
    }

    return Padding(
      padding: EdgeInsets.only(bottom: isMobile ? 18 : 22),
      child: _HomeFocusUpGuard(
        onMoveUp: isMobile ? null : onFocusHeader,
        onMoveDown: isMobile ? null : onMoveDown,
        child: _HomeHeroCarousel(
          slides: slides,
          isMobile: isMobile,
          topOverlayInset: topOverlayInset,
          palette: palette,
          onHeroFocused: onHeroFocused,
          onRegisterFocusHero: onRegisterFocusHero,
          onPlaySport: onPlaySport,
          onTuneChannel: onTuneChannel,
          onSelectMovie: onSelectMovie,
          onSelectSeries: onSelectSeries,
          onResumeVod: onResumeVod,
          onOpenContinueInfo: (vod) async {
            if (vod.contentType == MediaContentType.series) {
              final ctrl = ref.read(kromaControllerProvider.notifier);
              final summary = await ctrl.resolveSeriesForVodItem(vod);
              onSelectSeries(summary);
            } else {
              onSelectMovie(vod);
            }
          },
        ),
      ),
    );
  }
}

class _HomeContinueWatchingSection extends ConsumerWidget {
  final bool isMobile;
  final bool autoLoad;
  final _HomePalette palette;
  final ValueChanged<VodItem> onResumeVod;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;

  const _HomeContinueWatchingSection({
    required this.isMobile,
    required this.autoLoad,
    required this.palette,
    required this.onResumeVod,
    required this.onSelectMovie,
    required this.onSelectSeries,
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

    final ctrl = ref.read(kromaControllerProvider.notifier);
    final visible = continueWatching
        .take(PlatformCapabilities.isAndroidTv ? 10 : 12)
        .toList(growable: false);
    final railHeight = isMobile
        ? 166.0
        : (PlatformCapabilities.isAndroid ? 220.0 : 252.0);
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
        _HomeHorizontalRail(
          height: railHeight,
          isMobile: isMobile,
          horizontalPadding: palette.horizontalPad,
          itemSpacing: isMobile ? 12 : 16,
          itemScrollStep: 640,
          itemCount: visible.length,
          itemBuilder: (_, index) {
            final item = visible[index];
            if (!isMobile) {
              return ContinueWatchingCard(
                item: item,
                onTap: () => onResumeVod(item),
                onPlayFromStart: () =>
                    ctrl.playVod(item, startFromBeginning: true),
                onMoreInfo: () async {
                  if (item.contentType == MediaContentType.series) {
                    final summary = await ctrl.resolveSeriesForVodItem(item);
                    onSelectSeries(summary);
                  } else {
                    onSelectMovie(item);
                  }
                },
                onRemove: () => ctrl.removeFromContinueWatching(item),
                onNeedMetadata: autoLoad
                    ? () => ctrl.enrichContinueWatchingItemIfNeeded(item)
                    : null,
              );
            }
            return _HomeContinueCard(
              item: item,
              ink: palette.ink,
              inkSecondary: palette.inkSecondary,
              accent: palette.accent,
              onTap: () => onResumeVod(item),
              onNeedMetadata: autoLoad
                  ? () => ctrl.enrichContinueWatchingItemIfNeeded(item)
                  : null,
            );
          },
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

    final railHeight = isMobile
        ? 198.0
        : (PlatformCapabilities.isAndroid ? 240.0 : 256.0);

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
        _HomeHorizontalRail(
          height: railHeight,
          isMobile: isMobile,
          horizontalPadding: palette.horizontalPad,
          itemSpacing: isMobile ? 12 : 16,
          itemScrollStep: 640,
          itemCount: railSports.length,
          itemBuilder: (_, index) => _HomeSportRailCard(
            event: railSports[index],
            isMobile: isMobile,
            nowLocal: nowLocal,
            hairline: palette.hairline,
            hairlineStrong: palette.hairlineStrong,
            ink: palette.ink,
            inkMuted: palette.inkMuted,
            accent: palette.accent,
            onTap: () => onPlaySport(railSports[index]),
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
    final railHeight = isMobile
        ? 178.0
        : (PlatformCapabilities.isAndroid ? 222.0 : 254.0);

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
        _HomeHorizontalRail(
          height: railHeight,
          isMobile: isMobile,
          horizontalPadding: palette.horizontalPad,
          itemSpacing: isMobile ? 12 : 16,
          itemScrollStep: 640,
          itemCount: liveTvMovies.length,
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
          _HomeHorizontalRail(
            height: isMobile ? 136.0 : 164.0,
            isMobile: isMobile,
            horizontalPadding: palette.horizontalPad,
            itemSpacing: isMobile ? 10 : 14,
            itemScrollStep: 560,
            itemCount: liveChannels.length,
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

sealed class _HomeLatestEntry {
  const _HomeLatestEntry();
}

final class _HomeLatestMovieEntry extends _HomeLatestEntry {
  final VodItem movie;
  const _HomeLatestMovieEntry(this.movie);
}

final class _HomeLatestSeriesEntry extends _HomeLatestEntry {
  final SeriesSummary series;
  const _HomeLatestSeriesEntry(this.series);
}

class _HomeLatestQualitySection extends ConsumerWidget {
  final bool isMobile;
  final bool autoLoad;
  final _HomePalette palette;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final VoidCallback onSeeAllMovies;

  const _HomeLatestQualitySection({
    required this.isMobile,
    required this.autoLoad,
    required this.palette,
    required this.onSelectMovie,
    required this.onSelectSeries,
    required this.onSeeAllMovies,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          latestMovies: s.movieHomeData.latestQualityMovies,
          latestSeries: s.seriesHomeData.latestQualitySeries,
        ),
      ),
    );
    if (data.latestMovies.isEmpty && data.latestSeries.isEmpty) {
      return const SizedBox.shrink();
    }

    final maxItems = PlatformCapabilities.isAndroidTv ? 12 : 18;
    final entries = <_HomeLatestEntry>[];
    final seen = <String>{};
    var mi = 0;
    var si = 0;
    while (entries.length < maxItems &&
        (mi < data.latestMovies.length || si < data.latestSeries.length)) {
      if (mi < data.latestMovies.length) {
        final m = data.latestMovies[mi++];
        final k = 'm:${ChannelNameNormalizer.normalize(m.cleanTitle)}';
        if (seen.add(k)) {
          entries.add(_HomeLatestMovieEntry(m));
          if (entries.length >= maxItems) break;
        }
      }
      if (si < data.latestSeries.length) {
        final s = data.latestSeries[si++];
        final k = 's:${ChannelNameNormalizer.normalize(s.seriesName)}';
        if (seen.add(k)) {
          entries.add(_HomeLatestSeriesEntry(s));
        }
      }
    }
    if (entries.isEmpty) return const SizedBox.shrink();

    final ctrl = ref.read(kromaControllerProvider.notifier);
    final viewportW = MediaQuery.sizeOf(context).width;
    final compact = PlatformCapabilities.isAndroid || viewportW <= 1080;
    final posterW = isMobile ? 136.0 : (compact ? 162.0 : 196.0);
    final posterH = isMobile ? 204.0 : (compact ? 242.0 : 294.0);
    final expandedW = (posterW * 2.02).clamp(310.0, 360.0);

    return Column(
      key: const Key('home_latest_quality_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _HomeSectionHeader(
          title: 'Últimas novedades',
          isMobile: isMobile,
          horizontalPadding: palette.horizontalPad,
          ink: palette.ink,
          inkSecondary: palette.inkSecondary,
          onTapMore: onSeeAllMovies,
        ),
        _HomeHorizontalRail(
          height: isMobile ? posterH + 4 : posterH + 16,
          isMobile: isMobile,
          horizontalPadding: palette.horizontalPad,
          itemSpacing: isMobile ? 10 : 14,
          itemScrollStep: posterW * 3.2,
          itemCount: entries.length,
          itemBuilder: (_, index) {
            final entry = entries[index];
            if (isMobile) {
              return switch (entry) {
                _HomeLatestMovieEntry(:final movie) => _HomeMobilePosterCard(
                    title: movie.cleanTitle,
                    imageUrl: movie.posterUrl ?? movie.backdropUrl,
                    width: posterW,
                    height: posterH,
                    onTap: () => onSelectMovie(movie),
                  ),
                _HomeLatestSeriesEntry(:final series) => _HomeMobilePosterCard(
                    title: series.seriesName,
                    imageUrl: series.posterUrl ?? series.backdropUrl,
                    width: posterW,
                    height: posterH,
                    onTap: () => onSelectSeries(series),
                  ),
              };
            }
            return switch (entry) {
              _HomeLatestMovieEntry(:final movie) => VodPosterCard(
                  title: movie.cleanTitle,
                  logoUrl: VodDetailLogic.titleLogoUrl(movie.imdbId),
                  posterUrl: movie.posterUrl,
                  backdropUrl: movie.backdropUrl,
                  plot: movie.plot,
                  genres: movie.genres ??
                      (movie.canonicalGenre != 'Otros'
                          ? movie.canonicalGenre
                          : null),
                  year: movie.year,
                  rating: VodTaxonomy.effectiveQualityRating(
                    movie.rating,
                    movie.imdbRating,
                    movie.tmdbRating,
                  ),
                  metadataFetched: movie.metadataFetched &&
                      (movie.castNames != null && movie.castNames!.isNotEmpty),
                  topCenterPill:
                      ChannelNameNormalizer.extractBadgeFromName(movie.title),
                  subtitleExtra:
                      movie.platform != 'Otros' ? movie.platform : null,
                  watchProgress: movie.watchProgress,
                  isFavorite: movie.isFavorite,
                  collapsedWidth: posterW,
                  expandedWidth: expandedW,
                  onTap: () => onSelectMovie(movie),
                  onToggleFavorite: () => ctrl.toggleVodFavorite(movie),
                  onNeedMetadata: autoLoad
                      ? () => ctrl.enrichMovieIfNeeded(movie)
                      : null,
                ),
              _HomeLatestSeriesEntry(:final series) => VodPosterCard(
                  title: series.seriesName,
                  logoUrl: VodDetailLogic.titleLogoUrl(series.imdbId),
                  posterUrl: series.posterUrl,
                  backdropUrl: series.backdropUrl,
                  plot: series.plot,
                  genres: series.genres ??
                      (series.canonicalGenre != 'Otros'
                          ? series.canonicalGenre
                          : null),
                  year: series.year,
                  rating: VodTaxonomy.effectiveQualityRating(
                    series.rating,
                    series.imdbRating,
                    series.tmdbRating,
                  ),
                  metadataFetched: series.metadataFetched &&
                      (series.castNames != null &&
                          series.castNames!.isNotEmpty),
                  topCenterPill: series.seasonCount > 1
                      ? '${series.seasonCount} temp.'
                      : null,
                  subtitleExtra:
                      series.platform != 'Otros' ? series.platform : null,
                  isFavorite: series.isFavorite,
                  collapsedWidth: posterW,
                  expandedWidth: expandedW,
                  onTap: () => onSelectSeries(series),
                  onToggleFavorite: () => ctrl.toggleSeriesFavorite(series),
                  onNeedMetadata: autoLoad
                      ? () => ctrl.enrichSeriesIfNeeded(
                            series,
                            fetchCastIfMissing: true,
                          )
                      : null,
                ),
            };
          },
        ),
        SizedBox(height: isMobile ? 22 : 28),
      ],
    );
  }
}

class _HomeTopMoviesSection extends ConsumerWidget {
  final bool isMobile;
  final bool autoLoad;
  final _HomePalette palette;
  final ValueChanged<VodItem> onSelectMovie;
  final VoidCallback onSeeAllMovies;

  const _HomeTopMoviesSection({
    required this.isMobile,
    required this.autoLoad,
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
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final viewportW = MediaQuery.sizeOf(context).width;
    final compact = PlatformCapabilities.isAndroid || viewportW <= 1080;
    final posterW = compact ? 162.0 : 196.0;
    final posterH = compact ? 242.0 : 294.0;
    final expandedW = (posterW * 2.02).clamp(310.0, 360.0);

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
          _HomeHorizontalRail(
            height: isMobile ? 212.0 : posterH + 16,
            isMobile: isMobile,
            horizontalPadding: palette.horizontalPad,
            itemSpacing: isMobile ? 10 : 14,
            itemScrollStep: posterW * 3.2,
            itemCount: topMovies.length,
            itemBuilder: (_, index) {
              final m = topMovies[index];
              if (isMobile) {
                return _HomeRankedMobilePosterCard(
                  rank: index + 1,
                  title: m.cleanTitle,
                  imageUrl: m.posterUrl ?? m.backdropUrl,
                  onTap: () => onSelectMovie(m),
                );
              }
              return RankedPosterCard(
                rank: index + 1,
                posterCard: VodPosterCard(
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
                      (m.castNames != null && m.castNames!.isNotEmpty),
                  topCenterPill:
                      ChannelNameNormalizer.extractBadgeFromName(m.title),
                  subtitleExtra: m.platform != 'Otros' ? m.platform : null,
                  watchProgress: m.watchProgress,
                  isFavorite: m.isFavorite,
                  collapsedWidth: posterW,
                  expandedWidth: expandedW,
                  onTap: () => onSelectMovie(m),
                  onToggleFavorite: () => ctrl.toggleVodFavorite(m),
                  onNeedMetadata: autoLoad
                      ? () => ctrl.enrichMovieIfNeeded(m)
                      : null,
                ),
              );
            },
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
  final bool autoLoad;
  final _HomePalette palette;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final VoidCallback onSeeAllSeries;

  const _HomeTopSeriesSection({
    required this.isMobile,
    required this.autoLoad,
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
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final viewportW = MediaQuery.sizeOf(context).width;
    final compact = PlatformCapabilities.isAndroid || viewportW <= 1080;
    final posterW = compact ? 162.0 : 196.0;
    final posterH = compact ? 242.0 : 294.0;
    final expandedW = (posterW * 2.02).clamp(310.0, 360.0);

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
          _HomeHorizontalRail(
            height: isMobile ? 212.0 : posterH + 16,
            isMobile: isMobile,
            horizontalPadding: palette.horizontalPad,
            itemSpacing: isMobile ? 10 : 14,
            itemScrollStep: posterW * 3.2,
            itemCount: topSeries.length,
            itemBuilder: (_, index) {
              final s = topSeries[index];
              if (isMobile) {
                return _HomeRankedMobilePosterCard(
                  rank: index + 1,
                  title: s.seriesName,
                  imageUrl: (s.posterUrl?.trim().isNotEmpty ?? false)
                      ? s.posterUrl
                      : s.backdropUrl,
                  onTap: () => onSelectSeries(s),
                );
              }
              return RankedPosterCard(
                rank: index + 1,
                posterCard: VodPosterCard(
                  title: s.seriesName,
                  logoUrl: VodDetailLogic.titleLogoUrl(s.imdbId),
                  posterUrl: s.posterUrl,
                  backdropUrl: s.backdropUrl,
                  plot: s.plot,
                  genres: s.genres ??
                      (s.canonicalGenre != 'Otros' ? s.canonicalGenre : null),
                  year: s.year,
                  rating: VodTaxonomy.effectiveQualityRating(
                    s.rating,
                    s.imdbRating,
                    s.tmdbRating,
                  ),
                  metadataFetched: s.metadataFetched &&
                      (s.castNames != null && s.castNames!.isNotEmpty),
                  topCenterPill: s.seasonCount > 1
                      ? '${s.seasonCount} temp.'
                      : null,
                  subtitleExtra: s.platform != 'Otros' ? s.platform : null,
                  isFavorite: s.isFavorite,
                  collapsedWidth: posterW,
                  expandedWidth: expandedW,
                  onTap: () => onSelectSeries(s),
                  onToggleFavorite: () => ctrl.toggleSeriesFavorite(s),
                  onNeedMetadata: autoLoad
                      ? () => ctrl.enrichSeriesIfNeeded(
                            s,
                            fetchCastIfMissing: true,
                          )
                      : null,
                ),
              );
            },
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
  final double topOverlayInset;
  final _HomePalette palette;
  final VoidCallback? onHeroFocused;
  final ValueChanged<bool Function()?>? onRegisterFocusHero;
  final ValueChanged<SportEvent> onPlaySport;
  final ValueChanged<Channel> onTuneChannel;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final ValueChanged<VodItem> onResumeVod;
  final ValueChanged<VodItem>? onOpenContinueInfo;

  const _HomeHeroCarousel({
    required this.slides,
    required this.isMobile,
    this.topOverlayInset = 0.0,
    required this.palette,
    this.onHeroFocused,
    this.onRegisterFocusHero,
    required this.onPlaySport,
    required this.onTuneChannel,
    required this.onSelectMovie,
    required this.onSelectSeries,
    required this.onResumeVod,
    this.onOpenContinueInfo,
  });

  @override
  State<_HomeHeroCarousel> createState() => _HomeHeroCarouselState();
}

class _HomeHeroCarouselState extends State<_HomeHeroCarousel> {
  static const Duration _autoRotateInterval = Duration(milliseconds: 7500);

  late final PageController _pageController = PageController();
  final FocusNode _carouselFocusNode = FocusNode(
    debugLabel: 'HomeHeroCarousel',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final Map<int, FocusNode> _slidePrimaryFocusNodes = {};
  int _currentIndex = 0;
  int? _pendingFocusSlideIndex;
  Timer? _autoTimer;
  bool _disableAnimations = false;
  bool _hovered = false;
  bool _hasFocus = false;

  FocusNode _primaryFocusNodeForSlide(int idx) =>
      _slidePrimaryFocusNodes.putIfAbsent(
        idx,
        () => FocusNode(debugLabel: 'HomeHeroPrimaryCta_$idx'),
      );

  bool _focusActiveSlideCta() {
    if (!mounted || widget.isMobile || widget.slides.isEmpty) return false;
    final idx = _currentIndex.clamp(0, widget.slides.length - 1);
    final node = _slidePrimaryFocusNodes[idx];
    if (node != null && node.canRequestFocus) {
      node.requestFocus();
      return true;
    }
    final fallback = _carouselFocusNode.descendants
        .where(
          (n) =>
              n is! FocusScopeNode &&
              n.canRequestFocus &&
              !n.skipTraversal &&
              n.context != null,
        )
        .firstOrNull;
    if (fallback != null) {
      fallback.requestFocus();
      return true;
    }
    _scheduleSlideCtaFocus(idx);
    return false;
  }

  @override
  void initState() {
    super.initState();
    widget.onRegisterFocusHero?.call(_focusActiveSlideCta);
  }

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
    if (oldWidget.onRegisterFocusHero != widget.onRegisterFocusHero) {
      oldWidget.onRegisterFocusHero?.call(null);
      widget.onRegisterFocusHero?.call(_focusActiveSlideCta);
    }
    final staleKeys = _slidePrimaryFocusNodes.keys
        .where((idx) => idx >= widget.slides.length)
        .toList();
    for (final key in staleKeys) {
      _slidePrimaryFocusNodes.remove(key)?.dispose();
    }
    if (_currentIndex >= widget.slides.length) {
      final hadFocus = _hasFocus || _carouselFocusNode.hasFocus;
      final clamped = (widget.slides.length - 1).clamp(0, widget.slides.length);
      _currentIndex = clamped;
      if (_pageController.hasClients) {
        _pageController.jumpToPage(clamped);
      }
      if (hadFocus && widget.slides.isNotEmpty) {
        _scheduleSlideCtaFocus(clamped);
      }
    }
    if (oldWidget.slides.length != widget.slides.length) {
      _syncAutoRotateTimer();
    }
  }

  @override
  void dispose() {
    widget.onRegisterFocusHero?.call(null);
    _autoTimer?.cancel();
    _carouselFocusNode.dispose();
    for (final node in _slidePrimaryFocusNodes.values) {
      node.dispose();
    }
    _slidePrimaryFocusNodes.clear();
    _pageController.dispose();
    super.dispose();
  }

  void _scheduleSlideCtaFocus(int index) {
    if (widget.isMobile || index < 0 || index >= widget.slides.length) return;
    _pendingFocusSlideIndex = index;
    void tryFocus() {
      if (!mounted || _pendingFocusSlideIndex != index) return;
      final node = _slidePrimaryFocusNodes[index];
      if (node != null && node.canRequestFocus) {
        node.requestFocus();
        _pendingFocusSlideIndex = null;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => tryFocus());
  }

  void _syncAutoRotateTimer() {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (_disableAnimations || widget.slides.length <= 1) return;
    _autoTimer = Timer.periodic(_autoRotateInterval, (_) {
      if (!mounted ||
          _hovered ||
          _hasFocus ||
          _carouselFocusNode.hasFocus ||
          widget.slides.length <= 1) {
        return;
      }
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) return;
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
    final shouldRestoreFocus = !widget.isMobile &&
        (_hasFocus ||
            _carouselFocusNode.hasFocus ||
            _pendingFocusSlideIndex != null);
    if (!fromAuto) {
      _syncAutoRotateTimer();
    }
    if (_currentIndex != index) {
      setState(() => _currentIndex = index);
    }
    if (shouldRestoreFocus) {
      _scheduleSlideCtaFocus(index);
    }
    if (_pageController.hasClients) {
      if (_disableAnimations) {
        _pageController.jumpToPage(index);
        if (shouldRestoreFocus) {
          _scheduleSlideCtaFocus(index);
        }
      } else {
        unawaited(
          _pageController
              .animateToPage(
                index,
                duration: const Duration(milliseconds: 360),
                curve: Curves.easeOutCubic,
              )
              .then((_) {
            if (shouldRestoreFocus) {
              _scheduleSlideCtaFocus(index);
            }
          }),
        );
      }
    }
  }

  Widget _buildCarouselControls({bool showCounter = false}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showCounter) ...[
          Text(
            '${_currentIndex + 1}/${widget.slides.length}',
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: widget.palette.inkSecondary,
            ),
          ),
          const SizedBox(width: 10),
        ],
        for (var i = 0; i < widget.slides.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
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
                  height: 5,
                  decoration: BoxDecoration(
                    color: i == _currentIndex
                        ? widget.palette.ink
                        : widget.palette.ink.withValues(alpha: 0.30),
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final viewportH = MediaQuery.sizeOf(context).height;
    final baseHeroHeight = widget.isMobile
        ? 304.0
        : (viewportH * 0.50).clamp(356.0, 464.0).roundToDouble();
    final heroHeight = baseHeroHeight + widget.topOverlayInset;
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
        final shouldRestoreFocus = !widget.isMobile &&
            (_hasFocus ||
                _carouselFocusNode.hasFocus ||
                _pendingFocusSlideIndex == idx);
        if (_currentIndex != idx) {
          setState(() => _currentIndex = idx);
        }
        _syncAutoRotateTimer();
        if (shouldRestoreFocus) {
          _scheduleSlideCtaFocus(idx);
        }
      },
      itemBuilder: (context, idx) => _HomeHeroSlide(
        item: widget.slides[idx],
        isActive: idx == _currentIndex,
        hasMultipleSlides: hasMultiple,
        isMobile: widget.isMobile,
        topOverlayInset: widget.topOverlayInset,
        compactHeight: !widget.isMobile && viewportH < 700,
        nowLocal: nowLocal,
        palette: widget.palette,
        primaryCtaFocusNode:
            widget.isMobile ? null : _primaryFocusNodeForSlide(idx),
        onPrevSlide: hasMultiple ? _goPrev : null,
        onNextSlide: hasMultiple ? _goNext : null,
        onPlaySport: widget.onPlaySport,
        onTuneChannel: widget.onTuneChannel,
        onSelectMovie: widget.onSelectMovie,
        onSelectSeries: widget.onSelectSeries,
        onResumeVod: widget.onResumeVod,
        onOpenContinueInfo: widget.onOpenContinueInfo,
      ),
    );

    if (widget.isMobile) {
      // On mobile, place indicators in a dedicated row directly below the Hero
      // so dual-CTA slides never collide with controls.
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
      child: Focus(
        focusNode: _carouselFocusNode,
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) {
          _hasFocus = focused;
          if (focused) {
            widget.onHeroFocused?.call();
          } else if (_pendingFocusSlideIndex == null) {
            _syncAutoRotateTimer();
          }
        },
        child: MouseRegion(
          onEnter: (_) => _hovered = true,
          onExit: (_) => _hovered = false,
          child: SizedBox(
            key: const Key('unified_home_hero'),
            height: heroHeight,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                pager,
                // Seal any 1px subpixel anti-aliasing seam along the PageView bottom edge.
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 2,
                  child: IgnorePointer(
                    child: ColoredBox(color: widget.palette.canvas),
                  ),
                ),
                if (hasMultiple)
                  Positioned(
                    right: 32,
                    bottom: 18,
                    child: _buildCarouselControls(showCounter: true),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeHeroSlide extends StatelessWidget {
  final HomeHeroItem item;
  final bool isActive;
  final bool hasMultipleSlides;
  final bool isMobile;
  final double topOverlayInset;
  final bool compactHeight;
  final DateTime nowLocal;
  final _HomePalette palette;
  final FocusNode? primaryCtaFocusNode;
  final VoidCallback? onPrevSlide;
  final VoidCallback? onNextSlide;
  final ValueChanged<SportEvent> onPlaySport;
  final ValueChanged<Channel> onTuneChannel;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final ValueChanged<VodItem> onResumeVod;
  final ValueChanged<VodItem>? onOpenContinueInfo;

  const _HomeHeroSlide({
    required this.item,
    required this.isActive,
    required this.hasMultipleSlides,
    required this.isMobile,
    this.topOverlayInset = 0.0,
    this.compactHeight = false,
    required this.nowLocal,
    required this.palette,
    this.primaryCtaFocusNode,
    required this.onPrevSlide,
    required this.onNextSlide,
    required this.onPlaySport,
    required this.onTuneChannel,
    required this.onSelectMovie,
    required this.onSelectSeries,
    required this.onResumeVod,
    this.onOpenContinueInfo,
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
          color: isLive ? palette.canvas : palette.ink,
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
                .withValues(alpha: 0.56),
            right: palette.surface,
          );
    final compLogo = resolveCompetitionLogoUrl(event);
    final headline = formatSportCardHeadline(event);
    final channelGroup = event.hasChannels ? event.matchedChannels.first : null;
    final channelLabel = channelGroup != null
        ? formatCleanChannelTitle(channelGroup.displayName)
        : null;
    final channelLogo = channelGroup?.primaryChannel.logoUrl?.trim();
    final variantCount = event.allChannelVariants.length;
    final detail = event.statusDetail?.trim();
    final hasClock = detail != null &&
        detail.isNotEmpty &&
        detail.toLowerCase() != 'en directo';
    final officialLine = formatOfficialBroadcastLine(event);

    return Stack(
      fit: StackFit.expand,
      children: [
        // Vivid DAZN-style team gradient fading smoothly into canvas before edge
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          bottom: 2,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  colors.left,
                  colors.right,
                  palette.canvas,
                ],
                stops: const [0.0, 0.58, 1.0],
              ),
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                palette.canvas.withValues(alpha: 0.24),
                palette.canvas.withValues(alpha: 0.14),
                palette.canvas.withValues(alpha: 0.74),
                palette.canvas,
                palette.canvas,
              ],
              stops: const [0.0, 0.34, 0.68, 0.88, 1.0],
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
                  palette.canvas.withValues(alpha: 0.72),
                  palette.canvas.withValues(alpha: 0.22),
                  Colors.transparent,
                ],
                stops: const [0.0, 0.45, 0.85],
              ),
            ),
          ),
        Positioned(
          top: (isMobile ? 18 : 26) + topOverlayInset,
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
                    color: palette.ink.withValues(alpha: 0.92),
                  ),
                ),
              ),
            ],
          ),
        ),
        Positioned(
          top: (isMobile ? 60 : (compactHeight ? 68 : 88)) + topOverlayInset,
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
                      size: isMobile ? 56 : (compactHeight ? 62 : 76),
                    ),
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: isMobile ? 14 : 22,
                      ),
                      child: event.hasScore
                          ? Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: isMobile ? 12 : 16,
                                vertical: isMobile ? 6 : 8,
                              ),
                              decoration: BoxDecoration(
                                color: palette.canvas.withValues(alpha: 0.78),
                                borderRadius:
                                    BorderRadius.circular(AppRadii.md),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.14),
                                ),
                              ),
                              child: Text(
                                '${event.homeScore} - ${event.awayScore}',
                                style: TextStyle(
                                  fontFamily: AppFonts.display,
                                  fontSize: isMobile ? 28 : 36,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.0,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  color: palette.ink,
                                  height: 1.0,
                                ),
                              ),
                            )
                          : Text(
                              'vs',
                              style: TextStyle(
                                fontFamily: AppFonts.display,
                                fontSize: isMobile ? 26 : 32,
                                fontWeight: FontWeight.w700,
                                color: palette.ink.withValues(alpha: 0.85),
                                height: 1.0,
                              ),
                            ),
                    ),
                    FlatTeamCrest(
                      teamName: event.awayTeam!,
                      logoUrl: event.awayLogoUrl,
                      abbr: event.awayAbbr,
                      size: isMobile ? 56 : (compactHeight ? 62 : 76),
                    ),
                  ],
                )
              : Align(
                  alignment: Alignment.centerLeft,
                  child: CompetitionLogoBadge(
                    logoUrl: compLogo,
                    sport: event.sport,
                    accentColor: palette.ink,
                    size: isMobile ? 54 : 68,
                    withWell: false,
                    isMobile: isMobile,
                  ),
                ),
        ),
        Positioned(
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : (hasMultipleSlides ? 210 : 32),
          bottom: isMobile ? 14 : 18,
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
                  fontSize: isMobile ? 22 : (compactHeight ? 26 : 30),
                  fontWeight: FontWeight.w700,
                  color: palette.ink,
                  height: 1.14,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 8),
              if (channelLabel != null && channelLabel.isNotEmpty)
                Row(
                  children: [
                    if (channelLogo != null && channelLogo.isNotEmpty) ...[
                      ChannelLogoTile(
                        logoUrl: channelLogo,
                        channelName: channelLabel,
                        width: 30,
                        height: 20,
                        borderRadius: 4,
                      ),
                      const SizedBox(width: 8),
                    ] else ...[
                      Icon(
                        Icons.live_tv_rounded,
                        size: 14,
                        color: palette.accent,
                      ),
                      const SizedBox(width: 6),
                    ],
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
                          fontWeight: FontWeight.w600,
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
                    focusNode: primaryCtaFocusNode,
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
    final vod = movie.matchedVodMovie;
    final hasXtream = vod != null;
    final logoUrl = VodDetailLogic.titleLogoUrl(vod?.imdbId);
    final rating = movie.effectiveRating;
    final plot = (vod?.plot?.trim().isNotEmpty ?? false)
        ? vod!.plot!.trim()
        : movie.program.description?.trim();

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          bottom: 2,
          child: _HeroBackdropLayer(
            imageUrl: artUrl,
            canvas: palette.canvas,
            surface: palette.surface,
          ),
        ),
        _HeroDirectionalScrim(canvas: palette.canvas, isMobile: isMobile),
        Positioned(
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : (hasMultipleSlides ? 210 : 32),
          bottom: isMobile ? 14 : 18,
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
                const SizedBox(height: 10),
                VodDetailTitleMark(
                  title: movie.cleanTitle,
                  logoUrl: logoUrl,
                  palette: isMobile
                      ? VodDetailPalette.mobile
                      : VodDetailPalette.tv,
                  logoHeight: isMobile ? 42 : (compactHeight ? 52 : 66),
                  titleSize: isMobile ? 22 : (compactHeight ? 28 : 34),
                ),
                if (rating != null || movie.year != null) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (rating != null) RatingBadge(rating: rating),
                      if (movie.year != null)
                        Text(
                          '${movie.year}',
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: palette.inkSecondary,
                          ),
                        ),
                      if (vod != null &&
                          vod.genres != null &&
                          vod.genres!.trim().isNotEmpty)
                        Text(
                          vod.genres!
                              .split(',')
                              .take(2)
                              .map((g) => g.trim())
                              .join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: palette.inkSecondary,
                          ),
                        ),
                    ],
                  ),
                ],
                if (!isMobile &&
                    !compactHeight &&
                    plot != null &&
                    plot.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    plot,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 13,
                      height: 1.42,
                      color: palette.ink.withValues(alpha: 0.82),
                    ),
                  ),
                ],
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
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _HeroActionButton(
                      key: isActive
                          ? const Key('unified_home_hero_primary_cta')
                          : null,
                      focusNode: primaryCtaFocusNode,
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
                        onTap: () => onSelectMovie(vod),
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
    final apiGenres = vod.genres?.trim();
    final genreLabel = (apiGenres != null && apiGenres.isNotEmpty)
        ? apiGenres.split(',').take(2).map((g) => g.trim()).join(', ')
        : (vod.canonicalGenre.isNotEmpty && vod.canonicalGenre != 'Otros'
            ? vod.canonicalGenre
            : null);
    final subtitleParts = <String>[
      if (isContinue && vod.remainingTimeLabel.isNotEmpty)
        vod.remainingTimeLabel,
      if (!isContinue && genreLabel != null) genreLabel,
      if (!isContinue && vod.year != null) '${vod.year}',
      if (vod.platform.isNotEmpty && vod.platform != 'Otros') vod.platform,
    ];

    final logoUrl = VodDetailLogic.titleLogoUrl(vod.imdbId);
    final episodeTag = vod.contentType == MediaContentType.series
        ? vod.episodeCode
        : null;
    final unifiedRating = VodTaxonomy.effectiveQualityRating(
      vod.rating,
      vod.imdbRating,
      vod.tmdbRating,
    );
    final plot = vod.plot?.trim();
    final showInfoIcon = isContinue && onOpenContinueInfo != null;

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          bottom: 2,
          child: _HeroBackdropLayer(
            imageUrl: artUrl,
            canvas: palette.canvas,
            surface: palette.surface,
          ),
        ),
        _HeroDirectionalScrim(canvas: palette.canvas, isMobile: isMobile),
        Positioned(
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : (hasMultipleSlides ? 210 : 32),
          bottom: isMobile ? 14 : 18,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isMobile ? double.infinity : 640,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildCategoryBadge(
                  label: isContinue
                      ? (episodeTag != null
                          ? 'SEGUIR VIENDO · $episodeTag'
                          : 'SEGUIR VIENDO')
                      : 'PELÍCULA',
                ),
                const SizedBox(height: 10),
                VodDetailTitleMark(
                  title: title,
                  logoUrl: logoUrl,
                  palette: isMobile
                      ? VodDetailPalette.mobile
                      : VodDetailPalette.tv,
                  logoHeight: isMobile ? 44 : (compactHeight ? 52 : 68),
                  titleSize: isMobile ? 22 : (compactHeight ? 28 : 34),
                ),
                if (subtitleParts.isNotEmpty || unifiedRating != null) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (unifiedRating != null)
                        MultiSourceRatingBreakdown(
                          compositeRating: unifiedRating,
                          compact: true,
                        ),
                      if (subtitleParts.isNotEmpty)
                        Text(
                          subtitleParts.join(' · '),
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
                    ],
                  ),
                ],
                if (!isMobile &&
                    !compactHeight &&
                    plot != null &&
                    plot.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    plot,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 13,
                      height: 1.42,
                      color: palette.ink.withValues(alpha: 0.82),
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
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _HeroActionButton(
                      key: isActive
                          ? const Key('unified_home_hero_primary_cta')
                          : null,
                      focusNode: primaryCtaFocusNode,
                      icon: isContinue
                          ? Icons.play_arrow_rounded
                          : Icons.info_outline_rounded,
                      label: isContinue ? 'Continuar' : 'Ver ficha',
                      primary: true,
                      isMobile: isMobile,
                      palette: palette,
                      onArrowLeft: onPrevSlide,
                      onArrowRight: showInfoIcon ? null : onNextSlide,
                      onTap: () =>
                          isContinue ? onResumeVod(vod) : onSelectMovie(vod),
                    ),
                    if (showInfoIcon) ...[
                      const SizedBox(width: 10),
                      _HeroIconActionButton(
                        icon: Icons.info_outline_rounded,
                        tooltip: 'Más información',
                        isMobile: isMobile,
                        palette: palette,
                        onArrowRight: onNextSlide,
                        onTap: () => onOpenContinueInfo!(vod),
                      ),
                    ],
                  ],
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
    final apiGenres = series.genres?.trim();
    final genreLabel = (apiGenres != null && apiGenres.isNotEmpty)
        ? apiGenres.split(',').take(2).map((g) => g.trim()).join(', ')
        : (series.canonicalGenre.isNotEmpty && series.canonicalGenre != 'Otros'
            ? series.canonicalGenre
            : null);
    final subtitleParts = <String>[
      ?genreLabel,
      if (series.year != null) '${series.year}',
      if (series.seasonCount > 0)
        series.seasonCount == 1
            ? '1 temporada'
            : '${series.seasonCount} temporadas',
      if (series.platform.isNotEmpty && series.platform != 'Otros')
        series.platform,
    ];

    final logoUrl = VodDetailLogic.titleLogoUrl(series.imdbId);
    final unifiedRating = VodTaxonomy.effectiveQualityRating(
      series.rating,
      series.imdbRating,
      series.tmdbRating,
    );
    final plot = series.plot?.trim();

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          bottom: 2,
          child: _HeroBackdropLayer(
            imageUrl: artUrl,
            canvas: palette.canvas,
            surface: palette.surface,
          ),
        ),
        _HeroDirectionalScrim(canvas: palette.canvas, isMobile: isMobile),
        Positioned(
          left: isMobile ? 16 : 32,
          right: isMobile ? 16 : (hasMultipleSlides ? 210 : 32),
          bottom: isMobile ? 14 : 18,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isMobile ? double.infinity : 640,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildCategoryBadge(label: 'SERIE'),
                const SizedBox(height: 10),
                VodDetailTitleMark(
                  title: series.seriesName,
                  logoUrl: logoUrl,
                  palette: isMobile
                      ? VodDetailPalette.mobile
                      : VodDetailPalette.tv,
                  logoHeight: isMobile ? 44 : (compactHeight ? 52 : 68),
                  titleSize: isMobile ? 22 : (compactHeight ? 28 : 34),
                ),
                if (subtitleParts.isNotEmpty || unifiedRating != null) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (unifiedRating != null)
                        MultiSourceRatingBreakdown(
                          compositeRating: unifiedRating,
                          compact: true,
                        ),
                      if (subtitleParts.isNotEmpty)
                        Text(
                          subtitleParts.join(' · '),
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
                    ],
                  ),
                ],
                if (!isMobile &&
                    !compactHeight &&
                    plot != null &&
                    plot.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    plot,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 13,
                      height: 1.42,
                      color: palette.ink.withValues(alpha: 0.82),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                _HeroActionButton(
                  key: isActive
                      ? const Key('unified_home_hero_primary_cta')
                      : null,
                  focusNode: primaryCtaFocusNode,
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
      alignment: const Alignment(0, -0.42),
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
                canvas.withValues(alpha: 0.06),
                canvas.withValues(alpha: 0.28),
                canvas.withValues(alpha: 0.78),
                canvas,
                canvas,
              ],
              stops: const [0.0, 0.36, 0.70, 0.88, 1.0],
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
  final FocusNode? focusNode;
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
    this.focusNode,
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
    Widget buildChild(bool highlighted, bool focused) {
      final inner = AnimatedContainer(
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
                ? (primary ? Colors.transparent : palette.accent)
                : (primary ? Colors.transparent : palette.hairlineStrong),
            width: focused ? 1.5 : 1.0,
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

      if (isMobile) return inner;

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
            borderRadius: BorderRadius.circular(AppRadii.md + 3),
            border: Border.all(
              color: focused ? AppColors.focusRing : Colors.transparent,
              width: 2.2,
            ),
            boxShadow: focused
                ? [
                    BoxShadow(
                      color: (primary ? palette.accent : AppColors.focusRing)
                          .withValues(alpha: 0.42),
                      blurRadius: 14,
                      spreadRadius: 0.5,
                    ),
                  ]
                : null,
          ),
          child: inner,
        ),
      );
    }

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
      focusNode: focusNode,
      ensureVisibleOnFocus: false,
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

/// Circular icon-only secondary hero button (e.g. `(i)` Más información)
/// matching [VodHeroBanner]'s clean action row.
class _HeroIconActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool isMobile;
  final _HomePalette palette;
  final VoidCallback? onArrowRight;
  final VoidCallback onTap;

  const _HeroIconActionButton({
    required this.icon,
    required this.tooltip,
    required this.isMobile,
    required this.palette,
    this.onArrowRight,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final dim = isMobile ? 38.0 : 42.0;

    Widget buildCircle(bool highlighted, bool focused) => AnimatedScale(
          scale: (!isMobile && focused) ? 1.06 : 1.0,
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
            width: dim,
            height: dim,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: focused
                  ? AppColors.surfaceLift
                  : (highlighted
                      ? Colors.white.withValues(alpha: 0.22)
                      : palette.surface.withValues(alpha: 0.80)),
              border: Border.all(
                color: focused
                    ? AppColors.focusRing
                    : Colors.white.withValues(alpha: 0.18),
                width: focused ? 2.2 : 1.0,
              ),
              boxShadow: focused
                  ? [
                      BoxShadow(
                        color: AppColors.focusRing.withValues(alpha: 0.35),
                        blurRadius: 12,
                      ),
                    ]
                  : null,
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: 19,
              color: palette.ink,
            ),
          ),
        );

    if (isMobile) {
      return Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: buildCircle(false, false),
          ),
        ),
      );
    }

    final focusable = Tooltip(
      message: tooltip,
      child: TvFocusable(
        ensureVisibleOnFocus: false,
        onTap: onTap,
        builder: (_, highlighted, focused) => buildCircle(highlighted, focused),
      ),
    );

    if (onArrowRight == null) return focusable;

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowRight) {
          onArrowRight!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: focusable,
    );
  }
}

/// Shared horizontal rail with `Clip.none` focus/scale headroom and subtle
/// hover scroll arrows on desktop (matching [NuvioHorizontalShelf]).
class _HomeHorizontalRail extends StatefulWidget {
  final double height;
  final bool isMobile;
  final double horizontalPadding;
  final double itemSpacing;
  final double itemScrollStep;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  const _HomeHorizontalRail({
    required this.height,
    required this.isMobile,
    required this.horizontalPadding,
    required this.itemSpacing,
    required this.itemScrollStep,
    required this.itemCount,
    required this.itemBuilder,
  });

  @override
  State<_HomeHorizontalRail> createState() => _HomeHorizontalRailState();
}

class _HomeHorizontalRailState extends State<_HomeHorizontalRail> {
  final ScrollController _scrollCtrl = ScrollController();
  final ValueNotifier<({bool hovered, bool left, bool right})> _arrowNotifier =
      ValueNotifier<({bool hovered, bool left, bool right})>(
    (hovered: false, left: false, right: true),
  );
  bool _hasScrollListener = false;

  bool get _enableHoverArrows =>
      !widget.isMobile && !PlatformCapabilities.isAndroid;

  @override
  void initState() {
    super.initState();
    if (_enableHoverArrows) {
      _hasScrollListener = true;
      _scrollCtrl.addListener(_syncArrowVisibility);
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrowVisibility());
    }
  }

  @override
  void didUpdateWidget(covariant _HomeHorizontalRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_hasScrollListener && oldWidget.itemCount != widget.itemCount) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrowVisibility());
    }
  }

  @override
  void dispose() {
    if (_hasScrollListener) {
      _scrollCtrl.removeListener(_syncArrowVisibility);
    }
    _arrowNotifier.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _syncArrowVisibility() {
    if (!mounted || !_scrollCtrl.hasClients) return;
    final pos = _scrollCtrl.position;
    final left = pos.pixels > 8;
    final right = pos.pixels < (pos.maxScrollExtent - 8);
    final cur = _arrowNotifier.value;
    if (left != cur.left || right != cur.right) {
      _arrowNotifier.value = (hovered: cur.hovered, left: left, right: right);
    }
  }

  void _setHovered(bool hovered) {
    final cur = _arrowNotifier.value;
    if (cur.hovered != hovered) {
      _arrowNotifier.value = (hovered: hovered, left: cur.left, right: cur.right);
    }
  }

  void _scrollBy(double delta) {
    if (!_scrollCtrl.hasClients) return;
    final target = (_scrollCtrl.offset + delta).clamp(
      0.0,
      _scrollCtrl.position.maxScrollExtent,
    );
    final dur = AppMotion.duration(
      context,
      const Duration(milliseconds: 320),
    );
    if (dur == Duration.zero) {
      _scrollCtrl.jumpTo(target);
    } else {
      unawaited(
        _scrollCtrl.animateTo(
          target,
          duration: dur,
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = ListView.separated(
      controller: _scrollCtrl,
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: EdgeInsets.symmetric(
        horizontal: widget.horizontalPadding,
        vertical: widget.isMobile ? 2 : 8,
      ),
      itemCount: widget.itemCount,
      separatorBuilder: (_, _) => SizedBox(width: widget.itemSpacing),
      itemBuilder: widget.itemBuilder,
    );

    if (!_enableHoverArrows) {
      return SizedBox(height: widget.height, child: list);
    }

    return MouseRegion(
      onEnter: (_) => _setHovered(true),
      onExit: (_) => _setHovered(false),
      child: SizedBox(
        height: widget.height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            list,
            Positioned.fill(
              child: ValueListenableBuilder<
                  ({bool hovered, bool left, bool right})>(
                valueListenable: _arrowNotifier,
                builder: (context, arrows, _) {
                  if (!arrows.hovered || (!arrows.left && !arrows.right)) {
                    return const SizedBox.shrink();
                  }
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      if (arrows.left)
                        Positioned(
                          left: 8,
                          top: 0,
                          bottom: 16,
                          child: Center(
                            child: _HomeRailArrowButton(
                              icon: Icons.chevron_left_rounded,
                              onTap: () => _scrollBy(-widget.itemScrollStep),
                            ),
                          ),
                        ),
                      if (arrows.right)
                        Positioned(
                          right: 8,
                          top: 0,
                          bottom: 16,
                          child: Center(
                            child: _HomeRailArrowButton(
                              icon: Icons.chevron_right_rounded,
                              onTap: () => _scrollBy(widget.itemScrollStep),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeRailArrowButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _HomeRailArrowButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: AppColors.canvas.withValues(alpha: 0.84),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.50),
                blurRadius: 12,
              ),
            ],
          ),
          child: Icon(icon, color: AppColors.ink, size: 22),
        ),
      ),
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

class _HomeContinueCard extends StatefulWidget {
  final VodItem item;
  final Color ink;
  final Color inkSecondary;
  final Color accent;
  final VoidCallback onTap;
  final VoidCallback? onNeedMetadata;

  const _HomeContinueCard({
    required this.item,
    required this.ink,
    required this.inkSecondary,
    required this.accent,
    required this.onTap,
    this.onNeedMetadata,
  });

  @override
  State<_HomeContinueCard> createState() => _HomeContinueCardState();
}

class _HomeContinueCardState extends State<_HomeContinueCard> {
  bool _logoFailed = false;
  bool _requestedMeta = false;

  @override
  void initState() {
    super.initState();
    _triggerEnrichment();
  }

  @override
  void didUpdateWidget(covariant _HomeContinueCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.imdbId != widget.item.imdbId) {
      _logoFailed = false;
    }
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.seriesName != widget.item.seriesName) {
      _requestedMeta = false;
      _triggerEnrichment();
    }
  }

  void _triggerEnrichment() {
    final missingLogo =
        widget.item.imdbId == null || widget.item.imdbId!.trim().isEmpty;
    if (!_requestedMeta &&
        (!widget.item.metadataFetched || missingLogo) &&
        widget.onNeedMetadata != null) {
      _requestedMeta = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onNeedMetadata!();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    const cardW = 236.0;
    const imgH = 133.0;
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final cacheW = (cardW * dpr).round().clamp(240, 520);
    final art = (widget.item.backdropUrl?.trim().isNotEmpty ?? false)
        ? widget.item.backdropUrl
        : widget.item.posterUrl;
    final logoUrl = VodDetailLogic.titleLogoUrl(widget.item.imdbId);
    final hasLogo = logoUrl != null && !_logoFailed;
    final isEp = widget.item.contentType == MediaContentType.series;
    final displayTitle = isEp
        ? (widget.item.seriesName ?? widget.item.cleanTitle)
        : widget.item.cleanTitle;
    final rem = widget.item.hasResume
        ? widget.item.remainingTimeLabel
        : (isEp ? 'Siguiente · 0:00' : '');

    return GestureDetector(
      onTap: widget.onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: cardW,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: cardW,
              height: imgH,
              decoration: BoxDecoration(
                color: MobileColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.08),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (art != null && art.startsWith('http'))
                    CachedNetworkImage(
                      imageUrl: art,
                      fit: BoxFit.cover,
                      alignment: const Alignment(0, -0.35),
                      memCacheWidth: cacheW,
                      fadeInDuration: Duration.zero,
                      fadeOutDuration: Duration.zero,
                      errorWidget: (_, _, _) => MobileMediaImage(
                        imageUrl: null,
                        fallbackTitle: displayTitle,
                        width: cardW,
                        height: imgH,
                        borderRadius: 11,
                        cacheWidth: cacheW,
                      ),
                    )
                  else
                    MobileMediaImage(
                      imageUrl: art,
                      fallbackTitle: displayTitle,
                      width: cardW,
                      height: imgH,
                      borderRadius: 11,
                      cacheWidth: cacheW,
                    ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.45, 1.0],
                        colors: [
                          Colors.transparent,
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.80),
                        ],
                      ),
                    ),
                  ),
                  if (hasLogo)
                    Positioned(
                      left: 10,
                      right: 10,
                      bottom: widget.item.watchProgress > 0 ? 10 : 8,
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxHeight: 32,
                            maxWidth: cardW * 0.66,
                          ),
                          child: CachedNetworkImage(
                            imageUrl: logoUrl,
                            fit: BoxFit.contain,
                            alignment: Alignment.bottomLeft,
                            memCacheHeight: 100,
                            maxHeightDiskCache: 140,
                            fadeInDuration: Duration.zero,
                            fadeOutDuration: Duration.zero,
                            placeholder: (_, _) => const SizedBox.shrink(),
                            errorWidget: (_, _, _) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted && !_logoFailed) {
                                  setState(() => _logoFailed = true);
                                }
                              });
                              return const SizedBox.shrink();
                            },
                          ),
                        ),
                      ),
                    ),
                  if (widget.item.watchProgress > 0)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: widget.item.watchProgress.clamp(0.05, 1.0),
                        minHeight: 3,
                        backgroundColor: Colors.white24,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          widget.accent,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (!hasLogo) ...[
                    Flexible(
                      child: Text(
                        displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: widget.ink,
                        ),
                      ),
                    ),
                    if (isEp || rem.isNotEmpty) const SizedBox(width: 8),
                  ],
                  if (isEp) ...[
                    Text(
                      widget.item.episodeCode,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: widget.accent,
                      ),
                    ),
                    if (rem.isNotEmpty) const SizedBox(width: 6),
                  ],
                  if (rem.isNotEmpty)
                    hasLogo
                        ? Flexible(
                            child: Text(
                              rem,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AppFonts.sans,
                                fontSize: 12,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                color: widget.inkSecondary,
                              ),
                            ),
                          )
                        : Text(
                            rem,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 12,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: widget.inkSecondary,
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
}

class _HomeSportRailCard extends StatelessWidget {
  final SportEvent event;
  final bool isMobile;
  final DateTime nowLocal;
  final Color hairline;
  final Color hairlineStrong;
  final Color ink;
  final Color inkMuted;
  final Color accent;
  final VoidCallback onTap;

  const _HomeSportRailCard({
    required this.event,
    required this.isMobile,
    required this.nowLocal,
    required this.hairline,
    required this.hairlineStrong,
    required this.ink,
    required this.inkMuted,
    required this.accent,
    required this.onTap,
  });

  String? _buildQuietSubline(String? sessionTag) {
    final parts = <String>[];
    if (sessionTag != null && sessionTag.trim().isNotEmpty) {
      parts.add(sessionTag.trim());
    }
    final venue = event.venue?.trim();
    if (venue != null && venue.isNotEmpty) {
      parts.add(venue);
    }
    if (!event.hasChannels) {
      final official = formatOfficialBroadcastLine(event);
      if (official != null && official.isNotEmpty) {
        parts.add(official);
      }
    }
    if (parts.isEmpty) return null;
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = PlatformCapabilities.isAndroid;
    final cardW = isMobile ? 260.0 : (isAndroid ? 308.0 : 336.0);
    final parsedPass = event.hasMatchup ? null : parseEventPassTitle(event.title);
    final headline = formatSportCardHeadline(
      event,
      parsedPassHeadline: parsedPass?.headline,
    );
    final subline = _buildQuietSubline(parsedPass?.sessionTag);

    Widget buildCard(bool highlighted, bool focused) {
      final active = highlighted || focused;
      final borderRadius = BorderRadius.circular(12);
      final artwork = AnimatedContainer(
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 120),
        ),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: (!isAndroid && active)
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.50),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ]
              : null,
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: borderRadius,
          border: Border.all(
            color: focused
                ? AppColors.focusRing
                : (active
                    ? hairlineStrong
                    : (event.isLive
                        ? AppColors.onAirRed.withValues(alpha: 0.36)
                        : hairline)),
            width: focused ? 2.0 : 1.0,
          ),
        ),
        child: event.hasMatchup
            ? DiagonalMatchupArtwork(
                event: event,
                isMobile: isMobile,
                showChannelBadge: true,
              )
            : DiagonalCompetitionArtwork(
                event: event,
                isMobile: isMobile,
                showChannelBadge: true,
              ),
      );

      final tile = RepaintBoundary(
        child: SizedBox(
          width: cardW,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              artwork,
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      headline,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: isMobile ? 13 : 14,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: ink,
                        height: 1.2,
                      ),
                    ),
                    if (subline != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: !event.hasChannels ? accent : inkMuted,
                          height: 1.2,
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

      if (isMobile || isAndroid) return tile;
      return AnimatedScale(
        scale: active ? 1.025 : 1.0,
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 140),
        ),
        curve: Curves.easeOutCubic,
        child: tile,
      );
    }

    if (isMobile) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: buildCard(false, false),
      );
    }
    return TvFocusable(
      onTap: onTap,
      builder: (_, highlighted, focused) => buildCard(highlighted, focused),
    );
  }
}

/// Cinematic 16:9 card for a movie airing live (or starting soon) on an IPTV
/// channel: official transparent title logo over cinema art (no UI font stamped
/// over artwork), frosted channel badge + crisp live/kickoff pill, bottom amber
/// progress bar, unboxed clean caption below, and smooth 3-second dwell info
/// reveal on desktop/TV hover or D-Pad focus.
class _HomeLiveMovieCard extends StatefulWidget {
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
  State<_HomeLiveMovieCard> createState() => _HomeLiveMovieCardState();
}

class _HomeLiveMovieCardState extends State<_HomeLiveMovieCard> {
  static const Duration _dwellDelay = Duration(milliseconds: 3000);

  bool _isActive = false;
  bool _showDetails = false;
  bool _logoFailed = false;
  Timer? _dwellTimer;

  String? get _logoUrl =>
      VodDetailLogic.titleLogoUrl(widget.movie.matchedVodMovie?.imdbId);

  @override
  void didUpdateWidget(covariant _HomeLiveMovieCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.movie.matchedVodMovie?.imdbId !=
        widget.movie.matchedVodMovie?.imdbId) {
      _logoFailed = false;
    }
    if (oldWidget.movie.cleanTitle != widget.movie.cleanTitle) {
      _cancelDwell(resetDetails: true);
    }
  }

  @override
  void dispose() {
    _dwellTimer?.cancel();
    super.dispose();
  }

  void _syncActiveState(bool active) {
    if (active == _isActive) return;
    _isActive = active;
    if (active && !widget.isMobile) {
      _dwellTimer?.cancel();
      _dwellTimer = Timer(_dwellDelay, () {
        if (!mounted || !_isActive) return;
        setState(() => _showDetails = true);
      });
    } else {
      _cancelDwell(resetDetails: true);
    }
  }

  void _cancelDwell({required bool resetDetails}) {
    _dwellTimer?.cancel();
    _dwellTimer = null;
    if (resetDetails && _showDetails && mounted) {
      setState(() => _showDetails = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = PlatformCapabilities.isAndroid;
    final cardW = widget.isMobile ? 260.0 : (isAndroid ? 308.0 : 364.0);
    final imgH = (cardW * 9 / 16).roundToDouble();
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final memW = PlatformCapabilities.isAndroidTv
        ? (cardW * dpr).round().clamp(360, 520)
        : (cardW * dpr).round().clamp(400, 640);
    final artUrl = widget.movie.preferredLandscapeArt;
    final status = widget.movie.statusLabel(widget.nowLocal);
    final progress = widget.movie.progressAt(widget.nowLocal);
    final logoUrl = _logoUrl;
    final hasLogo = logoUrl != null && !_logoFailed;
    final vod = widget.movie.matchedVodMovie;
    final rating = widget.movie.effectiveRating;
    final genres = vod?.genres ??
        (vod != null && vod.canonicalGenre != 'Otros'
            ? vod.canonicalGenre
            : null);
    final plot = (vod?.plot?.trim().isNotEmpty ?? false)
        ? vod!.plot!.trim()
        : widget.movie.program.description?.trim();
    final cleanChannelName = formatCleanChannelTitle(widget.movie.channel.name);

    Widget buildCard(bool highlighted, bool focused) {
      final active = highlighted || focused;
      if (!widget.isMobile && active != _isActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _syncActiveState(active);
        });
      }
      final showExpandedInfo = !widget.isMobile && _showDetails && active;

      final frame = TweenAnimationBuilder<double>(
        tween: Tween<double>(end: showExpandedInfo ? 1.0 : 0.0),
        duration: AppMotion.duration(
          context,
          Duration(milliseconds: showExpandedInfo ? 380 : 260),
        ),
        curve: showExpandedInfo ? Curves.easeOutQuart : Curves.easeInOutCubic,
        builder: (context, t, _) {
          final borderRadius = BorderRadius.circular(12);
          final logoMaxH = lerpDouble(
            widget.isMobile ? 32.0 : 42.0,
            26.0,
            t,
          )!;
          return Container(
            width: cardW,
            height: imgH,
            decoration: BoxDecoration(
              color: widget.surface,
              borderRadius: borderRadius,
              boxShadow: (!isAndroid && active)
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.52),
                        blurRadius: 18,
                        offset: const Offset(0, 8),
                      ),
                    ]
                  : null,
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: borderRadius,
              border: Border.all(
                color: focused
                    ? AppColors.focusRing
                    : (highlighted
                        ? Colors.white.withValues(alpha: 0.45)
                        : widget.hairline),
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
                    alignment: widget.movie.hasBackdrop
                        ? Alignment.center
                        : const Alignment(0, -0.2),
                    memCacheWidth: memW,
                    filterQuality: FilterQuality.medium,
                    fadeInDuration: Duration.zero,
                    placeholder: (_, _) =>
                        ColoredBox(color: widget.surfaceRaised),
                    errorWidget: (_, _, _) => _LiveMovieEditorialFallback(
                      surface: widget.surface,
                      surfaceRaised: widget.surfaceRaised,
                    ),
                  )
                else
                  _LiveMovieEditorialFallback(
                    surface: widget.surface,
                    surfaceRaised: widget.surfaceRaised,
                  ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        widget.canvas.withValues(alpha: lerpDouble(0.42, 0.52, t)!),
                        widget.canvas.withValues(alpha: lerpDouble(0.06, 0.36, t)!),
                        widget.canvas.withValues(alpha: lerpDouble(0.76, 0.94, t)!),
                      ],
                      stops: const [0.0, 0.42, 1.0],
                    ),
                  ),
                ),
                // Top bar: frosted channel badge left + LIVE / white time pill right
                Positioned(
                  left: 10,
                  top: 9,
                  right: 10,
                  child: Row(
                    children: [
                      ChannelLogoTile(
                        logoUrl: widget.movie.channel.logoUrl,
                        channelName: widget.movie.channel.name,
                        width: 30,
                        height: 20,
                        borderRadius: 4,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: widget.canvas.withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(AppRadii.sm),
                          ),
                          child: Text(
                            cleanChannelName.isNotEmpty
                                ? cleanChannelName
                                : widget.movie.channel.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: widget.ink,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (widget.movie.isLive)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.onAirRed,
                            borderRadius: BorderRadius.circular(AppRadii.xs),
                          ),
                          child: const Text(
                            'EN DIRECTO',
                            style: TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                              color: AppColors.canvas,
                              height: 1.05,
                            ),
                          ),
                        )
                      else
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(AppRadii.xs),
                          ),
                          child: Text(
                            status.replaceFirst('A las ', ''),
                            style: const TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                              color: AppColors.canvas,
                              height: 1.05,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                // Bottom stage inside 16:9 frame: official transparent logo +
                // smooth 3s dwell metadata reveal
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: widget.movie.isLive ? 10 : 8,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hasLogo)
                        Align(
                          alignment: Alignment.bottomLeft,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: logoMaxH,
                              maxWidth: cardW * 0.66,
                            ),
                            child: CachedNetworkImage(
                              imageUrl: logoUrl,
                              fit: BoxFit.contain,
                              alignment: Alignment.bottomLeft,
                              memCacheHeight: 120,
                              maxHeightDiskCache: 160,
                              fadeInDuration: Duration.zero,
                              fadeOutDuration: Duration.zero,
                              placeholder: (_, _) => const SizedBox.shrink(),
                              errorWidget: (_, _, _) {
                                WidgetsBinding.instance
                                    .addPostFrameCallback((_) {
                                  if (mounted && !_logoFailed) {
                                    setState(() => _logoFailed = true);
                                  }
                                });
                                return const SizedBox.shrink();
                              },
                            ),
                          ),
                        ),
                      AnimatedSize(
                        duration: AppMotion.duration(
                          context,
                          const Duration(milliseconds: 280),
                        ),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.bottomLeft,
                        child: showExpandedInfo
                            ? Padding(
                                padding: EdgeInsets.only(
                                  top: hasLogo ? 6 : 0,
                                ),
                                child: VodInlineMetadataFooter(
                                  title: widget.movie.cleanTitle,
                                  showTitle: !hasLogo,
                                  year: widget.movie.year,
                                  rating: rating,
                                  genres: genres,
                                  plot: plot,
                                  maxPlotLines: 2,
                                  compact: true,
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
                if (widget.movie.isLive)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(
                      value: progress.clamp(0.04, 1.0),
                      minHeight: 3,
                      backgroundColor: Colors.white.withValues(alpha: 0.22),
                      valueColor: AlwaysStoppedAnimation(widget.accent),
                    ),
                  ),
              ],
            ),
          );
        },
      );

      final tile = RepaintBoundary(
        child: SizedBox(
          width: cardW,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              frame,
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 18),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (!hasLogo) ...[
                      Flexible(
                        child: Text(
                          widget.movie.cleanTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: widget.ink,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: widget.movie.isLive
                            ? widget.accent
                            : widget.inkSecondary,
                      ),
                    ),
                    if (rating != null) ...[
                      const SizedBox(width: 8),
                      RatingBadge(rating: rating),
                    ],
                    if (vod != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        'Xtream',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: widget.inkSecondary,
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

      if (widget.isMobile || isAndroid) return tile;
      return AnimatedScale(
        scale: active ? 1.025 : 1.0,
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 140),
        ),
        curve: Curves.easeOutCubic,
        child: tile,
      );
    }

    if (widget.isMobile) {
      return GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: buildCard(false, false),
      );
    }
    return TvFocusable(
      onTap: () {
        _cancelDwell(resetDetails: true);
        widget.onTap();
      },
      builder: (_, highlighted, focused) => buildCard(highlighted, focused),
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
    final isAndroid = PlatformCapabilities.isAndroid;
    final cardW = isMobile ? 184.0 : (isAndroid ? 220.0 : 240.0);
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
    final padV = isMobile ? 10.0 : 12.0;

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

    Widget buildCard(bool highlighted, bool focused) {
      final active = highlighted || focused;
      final borderRadius = BorderRadius.circular(12);
      final card = RepaintBoundary(
        child: Container(
          width: cardW,
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [gradA, gradB],
            ),
            boxShadow: (!isAndroid && active)
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.48),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: borderRadius,
            border: Border.all(
              color: focused
                  ? AppColors.focusRing
                  : (isPlaying
                      ? accent.withValues(alpha: 0.7)
                      : (highlighted
                          ? Colors.white.withValues(alpha: 0.36)
                          : hairlineStrong)),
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
                                  fontSize: 11,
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
                                fontSize: 11,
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
                          fontSize: 11,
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

      if (isMobile || isAndroid) return card;
      return AnimatedScale(
        scale: active ? 1.025 : 1.0,
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 140),
        ),
        curve: Curves.easeOutCubic,
        child: card,
      );
    }

    if (isMobile) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: buildCard(false, false),
      );
    }
    return TvFocusable(
      onTap: onTap,
      builder: (_, highlighted, focused) => buildCard(highlighted, focused),
    );
  }
}

/// Pure art-first 2:3 poster tile for Mobile OLED Home rails (no title or
/// rating badge cluttering the artwork).
class _HomeMobilePosterCard extends StatelessWidget {
  final String title;
  final String? imageUrl;
  final double width;
  final double height;
  final VoidCallback onTap;

  const _HomeMobilePosterCard({
    required this.title,
    required this.imageUrl,
    required this.width,
    required this.height,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final cacheW = (width * dpr).round().clamp(180, 360);

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.08),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: MobileMediaImage(
          imageUrl: imageUrl,
          fallbackTitle: title,
          width: width,
          height: height,
          borderRadius: AppRadii.md,
          cacheWidth: cacheW,
        ),
      ),
    );
  }
}

/// Clean art-first 2:3 ranked poster tile for Mobile OLED with a bottom-left
/// editorial `OutlinedRankNumber` aligned flush with the poster edge.
class _HomeRankedMobilePosterCard extends StatelessWidget {
  final int rank;
  final String title;
  final String? imageUrl;
  final VoidCallback onTap;

  const _HomeRankedMobilePosterCard({
    required this.rank,
    required this.title,
    required this.imageUrl,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const posterW = 134.0;
    const posterH = 202.0;
    const totalW = posterW + 18.0;
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final cacheW = (posterW * dpr).round().clamp(180, 340);

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: totalW,
        height: posterH,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 18,
              right: 0,
              top: 0,
              bottom: 0,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: MobileMediaImage(
                  imageUrl: imageUrl,
                  fallbackTitle: title,
                  width: posterW,
                  height: posterH,
                  borderRadius: AppRadii.md,
                  cacheWidth: cacheW,
                ),
              ),
            ),
            Positioned(
              left: 0,
              bottom: -2,
              child: OutlinedRankNumber(
                rank: rank,
                fontSize: rank >= 10 ? 52 : 62,
              ),
            ),
          ],
        ),
      ),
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
  final bool Function()? onMoveDown;
  final Widget child;

  const _HomeFocusUpGuard({
    this.onMoveUp,
    this.onMoveDown,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (onMoveUp == null && onMoveDown == null) return child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
            onMoveUp != null) {
          onMoveUp!();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
            onMoveDown != null &&
            onMoveDown!()) {
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: child,
    );
  }
}
