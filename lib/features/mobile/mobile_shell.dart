import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/channel.dart';
import '../../data/models/vod_item.dart';
import '../../player/iptv_player_controller.dart';
import '../account/account_dialog.dart';
import '../onboarding/playlist_setup_dialog.dart';
import '../sports/sports_provider.dart';
import '../sports/sports_tab_view.dart';
import 'mobile_fullscreen_player.dart';
import 'mobile_home_tab.dart';
import 'mobile_live_tv_tab.dart';
import 'mobile_sheets.dart';
import 'mobile_theme.dart';
import 'mobile_vod_tabs.dart';
import '../../core/utils/app_log.dart';

enum MobileNavTab { home, sports, liveTv, movies, series, favorites }

/// Portrait-first mobile shell for KromaTV on Android smartphones.
/// Keeps all browsing vertical and switches to landscape only when playing
/// fullscreen video (Live TV fullscreen or Movies/Series playback).
class KromaMobileShell extends ConsumerStatefulWidget {
  const KromaMobileShell({super.key});

  @override
  ConsumerState<KromaMobileShell> createState() => _KromaMobileShellState();
}

class _KromaMobileShellState extends ConsumerState<KromaMobileShell> {
  MobileNavTab _activeTab = MobileNavTab.home;
  final Set<MobileNavTab> _visitedTabs = {MobileNavTab.home};
  final MobileLiveTvController _liveTvController = MobileLiveTvController();

  void _selectTab(MobileNavTab tab) {
    if (_activeTab == tab) return;
    HapticFeedback.selectionClick();
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final state = ref.read(kromaControllerProvider);

    // Stop active Live TV stream when leaving TV for Pelis/Series/Home/Favorites
    if (_activeTab == MobileNavTab.liveTv &&
        tab != MobileNavTab.liveTv &&
        state.playingChannel != null) {
      unawaited(ctrl.stopLivePlayback(showFeedback: false));
    }

    ctrl.setMobileVodTabActive(
      movies: tab == MobileNavTab.movies,
      series: tab == MobileNavTab.series,
    );
    if (tab == MobileNavTab.sports) {
      unawaited(
        ref.read(sportsScheduleProvider.notifier).ensureLoaded(fullWeek: true),
      );
    } else if (tab == MobileNavTab.movies) {
      unawaited(
        ctrl.ensureMoviesLoaded(includeExplorerList: true, liteOnly: false),
      );
    } else if (tab == MobileNavTab.series) {
      unawaited(
        ctrl.ensureSeriesLoaded(includeExplorerList: true, liteOnly: false),
      );
    }

    setState(() {
      _visitedTabs.add(tab);
      _activeTab = tab;
    });
  }

  Future<void> _openLiveChannel(Channel channel) async {
    final ctrl = ref.read(kromaControllerProvider.notifier);
    ctrl.setMobileVodTabActive(movies: false, series: false);
    setState(() {
      _visitedTabs.add(MobileNavTab.liveTv);
      _activeTab = MobileNavTab.liveTv;
    });
    _liveTvController.showPlayingChannel();
    await ctrl.playChannel(channel, keepGuideOpen: true);
  }

  Future<void> _openMovieDetail(VodItem movie) async {
    await MobileMovieDetailSheet.show(
      context,
      movie: movie,
      onPlay: (item, {bool resume = true}) async {
        final ctrl = ref.read(kromaControllerProvider.notifier);
        await ctrl.playVod(item, startFromBeginning: !resume);
        if (!mounted) return;
        await MobileFullscreenPlayerScreen.open(context, stopVodOnExit: true);
      },
      onSelectPerson: (name) async {
        final ctrl = ref.read(kromaControllerProvider.notifier);
        await ctrl.updateMovieExplorerFilters(person: name);
        if (!mounted) return;
        _selectTab(MobileNavTab.movies);
      },
      onOpenSimilar: (item) {
        unawaited(_openMovieDetail(item));
      },
    );
  }

  Future<void> _openSeriesDetail(SeriesSummary series) async {
    await MobileSeriesDetailSheet.show(
      context,
      series: series,
      onPlayEpisode: (episode, allEpisodes) async {
        final ctrl = ref.read(kromaControllerProvider.notifier);
        await ctrl.playVod(
          episode,
          seriesEpisodes: allEpisodes,
          startFromBeginning: !episode.hasResume,
        );
        if (!mounted) return;
        await MobileFullscreenPlayerScreen.open(context, stopVodOnExit: true);
      },
      onSelectPerson: (name) async {
        final ctrl = ref.read(kromaControllerProvider.notifier);
        await ctrl.updateSeriesExplorerFilters(person: name);
        if (!mounted) return;
        _selectTab(MobileNavTab.series);
      },
      onOpenSimilar: (item) {
        unawaited(_openSeriesDetail(item));
      },
    );
  }

  Future<void> _resumeVodDirectly(VodItem item) async {
    final ctrl = ref.read(kromaControllerProvider.notifier);
    if (item.contentType == MediaContentType.series) {
      final summary = await ctrl.resolveSeriesForVodItem(item);
      final repo = ref.read(iptvRepositoryProvider);
      List<VodItem> episodes = const [];
      try {
        episodes = await repo.getEpisodesForSeries(
          summary.seriesName,
          playlistId: summary.playlistId,
          seriesSummary: summary,
        );
      } catch (e, st) {
        AppLog.swallowed('lib/features/mobile/mobile_shell.dart: swallowed error', e, st);
      }
      await ctrl.playVod(
        item,
        seriesEpisodes: episodes,
        startFromBeginning: false,
      );
    } else {
      await ctrl.playVod(item, startFromBeginning: false);
    }
    if (!mounted) return;
    await MobileFullscreenPlayerScreen.open(context, stopVodOnExit: true);
  }

  void _openSearch({String? initialQuery}) {
    MobileSearchSheet.show(
      context,
      initialQuery: initialQuery,
      onSelectChannel: _openLiveChannel,
      onSelectMovie: _openMovieDetail,
      onSelectSeries: _openSeriesDetail,
    );
  }

  void _openAccount() {
    AccountDialog.show(context);
  }

  void _openSettings() {
    MobileSettingsSheet.show(context);
  }

  @override
  Widget build(BuildContext context) {
    final shellState = ref.watch(
      kromaControllerProvider.select(
        (s) => (isLoadingData: s.isLoadingData, hasPlaylists: s.hasPlaylists),
      ),
    );

    // Show clean onboarding screen if user has no playlists configured yet
    if (!shellState.isLoadingData && !shellState.hasPlaylists) {
      return Scaffold(
        backgroundColor: MobileColors.canvas,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const KromaWordmark(),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _openAccount,
                      icon: const Icon(Icons.cloud_sync_outlined, size: 20),
                      label: const Text('Iniciar sesión con tu cuenta Kroma'),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const PlaylistSetupDialog(isFirstRun: true),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_activeTab == MobileNavTab.liveTv &&
            _liveTvController.handleBack()) {
          return;
        }
        if (_activeTab != MobileNavTab.home) {
          _selectTab(MobileNavTab.home);
        }
      },
      child: Scaffold(
        backgroundColor: MobileColors.canvas,
        extendBody: true,
        body: Stack(
          children: [
            IndexedStack(
              index: _activeTab.index,
              children: [
                MobileHomeTab(
                  onOpenSearch: _openSearch,
                  onSearchChannel: (q) => _openSearch(initialQuery: q),
                  onOpenAccount: _openAccount,
                  onOpenSettings: _openSettings,
                  onSelectMovie: _openMovieDetail,
                  onSelectSeries: _openSeriesDetail,
                  onSelectRecentChannel: _openLiveChannel,
                  onResumeVod: _resumeVodDirectly,
                  onSeeAllSports: () => _selectTab(MobileNavTab.sports),
                  onSeeAllMovies: () => _selectTab(MobileNavTab.movies),
                  onSeeAllSeries: () => _selectTab(MobileNavTab.series),
                  onSeeAllTv: () => _selectTab(MobileNavTab.liveTv),
                ),
                if (_visitedTabs.contains(MobileNavTab.sports))
                  SportsTabView(
                    isMobile: true,
                    isActive: _activeTab == MobileNavTab.sports,
                    autoLoad: false,
                    onPlayChannel: _openLiveChannel,
                    onSearchChannel: (q) => _openSearch(initialQuery: q),
                  )
                else
                  const SizedBox.shrink(),
                if (_visitedTabs.contains(MobileNavTab.liveTv))
                  MobileLiveTvTab(
                    controller: _liveTvController,
                    onOpenSearch: _openSearch,
                    onOpenFullscreen: () => MobileFullscreenPlayerScreen.open(
                      context,
                      stopVodOnExit: false,
                    ),
                  )
                else
                  const SizedBox.shrink(),
                if (_visitedTabs.contains(MobileNavTab.movies))
                  MobileMoviesTab(
                    onOpenSearch: _openSearch,
                    onSelectMovie: _openMovieDetail,
                  )
                else
                  const SizedBox.shrink(),
                if (_visitedTabs.contains(MobileNavTab.series))
                  MobileSeriesTab(
                    onOpenSearch: _openSearch,
                    onSelectSeries: _openSeriesDetail,
                  )
                else
                  const SizedBox.shrink(),
                if (_visitedTabs.contains(MobileNavTab.favorites))
                  MobileFavoritesTab(
                    onOpenSearch: _openSearch,
                    onSelectChannel: _openLiveChannel,
                    onSelectMovie: _openMovieDetail,
                    onSelectSeries: _openSeriesDetail,
                  )
                else
                  const SizedBox.shrink(),
              ],
            ),

            // Status toast overlay (isolated so toasts never rebuild the tab stack)
            const _MobileStatusToastOverlay(),
          ],
        ),
        bottomNavigationBar: _MobileBottomNavBar(
          activeTab: _activeTab,
          onSelect: _selectTab,
        ),
      ),
    );
  }
}

class _MobileNavSpec {
  final MobileNavTab tab;
  final Key itemKey;
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final String? compactLabel;
  final bool showLiveIndicator;

  const _MobileNavSpec({
    required this.tab,
    required this.itemKey,
    required this.icon,
    required this.activeIcon,
    required this.label,
    this.compactLabel,
    this.showLiveIndicator = false,
  });
}

class _MobileBottomNavBar extends StatefulWidget {
  final MobileNavTab activeTab;
  final ValueChanged<MobileNavTab> onSelect;

  const _MobileBottomNavBar({
    required this.activeTab,
    required this.onSelect,
  });

  @override
  State<_MobileBottomNavBar> createState() => _MobileBottomNavBarState();
}

class _MobileBottomNavBarState extends State<_MobileBottomNavBar> {
  static const List<_MobileNavSpec> _tabs = [
    _MobileNavSpec(
      tab: MobileNavTab.home,
      itemKey: Key('mobile_nav_home'),
      icon: Icons.home_outlined,
      activeIcon: Icons.home_rounded,
      label: 'Inicio',
    ),
    _MobileNavSpec(
      tab: MobileNavTab.sports,
      itemKey: Key('mobile_nav_sports'),
      icon: Icons.sports_soccer_outlined,
      activeIcon: Icons.sports_soccer_rounded,
      label: 'Deportes',
    ),
    _MobileNavSpec(
      tab: MobileNavTab.liveTv,
      itemKey: Key('mobile_nav_liveTv'),
      icon: Icons.live_tv_outlined,
      activeIcon: Icons.live_tv_rounded,
      label: 'TV',
      showLiveIndicator: true,
    ),
    _MobileNavSpec(
      tab: MobileNavTab.movies,
      itemKey: Key('mobile_nav_movies'),
      icon: Icons.movie_outlined,
      activeIcon: Icons.movie_rounded,
      label: 'Películas',
      compactLabel: 'Pelis',
    ),
    _MobileNavSpec(
      tab: MobileNavTab.series,
      itemKey: Key('mobile_nav_series'),
      icon: Icons.video_library_outlined,
      activeIcon: Icons.video_library_rounded,
      label: 'Series',
    ),
    _MobileNavSpec(
      tab: MobileNavTab.favorites,
      itemKey: Key('mobile_nav_favorites'),
      icon: Icons.star_outline_rounded,
      activeIcon: Icons.star_rounded,
      label: 'Favoritos',
    ),
  ];

  bool _isDragging = false;
  double? _dragPillLeft;
  int? _dragHoveredIndex;

  void _updateDrag(double localDx, double innerWidth, double tabWidth) {
    final maxLeft = math.max(0.0, innerWidth - tabWidth);
    final left = (localDx - tabWidth / 2).clamp(0.0, maxLeft);
    final hovered = (localDx / tabWidth).floor().clamp(0, _tabs.length - 1);
    if (_dragHoveredIndex != hovered) {
      HapticFeedback.selectionClick();
    }
    setState(() {
      _isDragging = true;
      _dragPillLeft = left;
      _dragHoveredIndex = hovered;
    });
  }

  void _endDrag() {
    final targetIndex = _dragHoveredIndex;
    setState(() {
      _isDragging = false;
      _dragPillLeft = null;
      _dragHoveredIndex = null;
    });
    if (targetIndex != null) {
      final targetTab = _tabs[targetIndex].tab;
      if (targetTab != widget.activeTab) {
        widget.onSelect(targetTab);
      }
    }
  }

  void _cancelDrag() {
    if (!_isDragging) return;
    setState(() {
      _isDragging = false;
      _dragPillLeft = null;
      _dragHoveredIndex = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pillDuration = _isDragging
        ? Duration.zero
        : AppMotion.duration(context, const Duration(milliseconds: 260));
    final scaleDuration = AppMotion.duration(
      context,
      const Duration(milliseconds: 160),
    );
    final visualIndex =
        _isDragging && _dragHoveredIndex != null
            ? _dragHoveredIndex!
            : widget.activeTab.index;

    return SafeArea(
      key: const Key('mobile_bottom_nav_bar'),
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 360;
          final barHeight = compact ? 56.0 : 60.0;
          final sideMargin = compact ? 8.0 : 12.0;
          final bottomMargin = compact ? 8.0 : 10.0;

          return Padding(
            padding: EdgeInsets.fromLTRB(
              sideMargin,
              0,
              sideMargin,
              bottomMargin,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                boxShadow: [
                  BoxShadow(
                    color: MobileColors.canvas.withValues(alpha: 0.44),
                    blurRadius: 24,
                    spreadRadius: -2,
                    offset: const Offset(0, 10),
                  ),
                  BoxShadow(
                    color: MobileColors.canvas.withValues(alpha: 0.24),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                  child: SizedBox(
                    height: barHeight,
                    child: CustomPaint(
                      foregroundPainter: const _LiquidGlassBorderPainter(),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: MobileColors.canvas.withValues(alpha: 0.46),
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                MobileColors.ink.withValues(alpha: 0.11),
                                MobileColors.ink.withValues(alpha: 0.03),
                                MobileColors.ink.withValues(alpha: 0.06),
                              ],
                              stops: const [0.0, 0.52, 1.0],
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: LayoutBuilder(
                              builder: (context, innerConstraints) {
                                final innerWidth = innerConstraints.maxWidth;
                                final innerHeight = innerConstraints.maxHeight;
                                final tabWidth = innerWidth / _tabs.length;
                                final pillLeft =
                                    _isDragging && _dragPillLeft != null
                                        ? _dragPillLeft!
                                        : widget.activeTab.index * tabWidth;

                                return GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onHorizontalDragStart: (details) =>
                                      _updateDrag(
                                        details.localPosition.dx,
                                        innerWidth,
                                        tabWidth,
                                      ),
                                  onHorizontalDragUpdate: (details) =>
                                      _updateDrag(
                                        details.localPosition.dx,
                                        innerWidth,
                                        tabWidth,
                                      ),
                                  onHorizontalDragEnd: (_) => _endDrag(),
                                  onHorizontalDragCancel: _cancelDrag,
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      AnimatedPositioned(
                                        duration: pillDuration,
                                        curve: Curves.easeOutCubic,
                                        left: pillLeft,
                                        top: 0,
                                        width: tabWidth,
                                        height: innerHeight,
                                        child: IgnorePointer(
                                          child: AnimatedScale(
                                            scale: _isDragging ? 1.03 : 1.0,
                                            duration: scaleDuration,
                                            curve: Curves.easeOutCubic,
                                            child: DecoratedBox(
                                              key: const Key(
                                                'mobile_nav_active_pill',
                                              ),
                                              decoration: BoxDecoration(
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      AppRadii.pill,
                                                    ),
                                                gradient: LinearGradient(
                                                  begin: Alignment.topCenter,
                                                  end: Alignment.bottomCenter,
                                                  colors: [
                                                    MobileColors.ink
                                                        .withValues(
                                                          alpha: _isDragging
                                                              ? 0.24
                                                              : 0.19,
                                                        ),
                                                    MobileColors.ink
                                                        .withValues(
                                                          alpha: _isDragging
                                                              ? 0.15
                                                              : 0.12,
                                                        ),
                                                  ],
                                                ),
                                                border: Border.all(
                                                  color: MobileColors.ink
                                                      .withValues(
                                                        alpha: _isDragging
                                                            ? 0.30
                                                            : 0.22,
                                                      ),
                                                  width: 0.9,
                                                ),
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: MobileColors.canvas
                                                        .withValues(
                                                          alpha: 0.18,
                                                        ),
                                                    blurRadius: 8,
                                                    offset: const Offset(0, 2),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          for (
                                            var i = 0;
                                            i < _tabs.length;
                                            i++
                                          )
                                            Expanded(
                                              child: _NavItem(
                                                spec: _tabs[i],
                                                selected:
                                                    widget.activeTab ==
                                                    _tabs[i].tab,
                                                highlighted: visualIndex == i,
                                                compact: compact,
                                                onTap: () => widget.onSelect(
                                                  _tabs[i].tab,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _LiquidGlassBorderPainter extends CustomPainter {
  const _LiquidGlassBorderPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular(size.height / 2),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..isAntiAlias = true
      ..shader = ui.Gradient.linear(
        Offset(0, rect.top),
        Offset(0, rect.bottom),
        [
          MobileColors.ink.withValues(alpha: 0.30),
          MobileColors.ink.withValues(alpha: 0.14),
          MobileColors.ink.withValues(alpha: 0.08),
        ],
        const [0.0, 0.45, 1.0],
      );
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassBorderPainter oldDelegate) => false;
}

class _NavItem extends StatelessWidget {
  final _MobileNavSpec spec;
  final bool selected;
  final bool highlighted;
  final bool compact;
  final VoidCallback onTap;

  const _NavItem({
    required this.spec,
    required this.selected,
    required this.highlighted,
    required this.compact,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final iconSize = compact ? 19.0 : 21.0;
    final color = highlighted
        ? MobileColors.ink
        : MobileColors.ink.withValues(alpha: 0.70);
    final displayLabel =
        compact && spec.compactLabel != null ? spec.compactLabel! : spec.label;

    final iconWidget = spec.showLiveIndicator
        ? _LiveTvNavBadgeIcon(
            icon: highlighted ? spec.activeIcon : spec.icon,
            size: iconSize,
            color: color,
          )
        : Icon(
            highlighted ? spec.activeIcon : spec.icon,
            size: iconSize,
            color: color,
          );

    return Semantics(
      button: true,
      selected: selected,
      label: spec.label,
      excludeSemantics: true,
      child: Tooltip(
        message: spec.label,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: spec.itemKey,
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppRadii.pill),
            splashColor: MobileColors.ink.withValues(alpha: 0.08),
            highlightColor: Colors.transparent,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 1.5 : 2.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  iconWidget,
                  SizedBox(height: compact ? 2 : 3),
                  Text(
                    displayLabel,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: compact ? 9.0 : 10.0,
                      fontWeight: highlighted
                          ? FontWeight.w600
                          : FontWeight.w500,
                      letterSpacing: -0.2,
                      color: color,
                      height: 1.1,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Isolated ConsumerWidget so live-channel indicator updates never rebuild the
/// rest of the bottom dock.
class _LiveTvNavBadgeIcon extends ConsumerWidget {
  final IconData icon;
  final double size;
  final Color color;

  const _LiveTvNavBadgeIcon({
    required this.icon,
    required this.size,
    required this.color,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isPlayingLive = ref.watch(
      kromaControllerProvider.select((s) => s.playingChannel != null),
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(icon, size: size, color: color),
        if (isPlayingLive)
          Positioned(
            top: -2,
            right: -3,
            child: Container(
              key: const Key('mobile_nav_tv_live_dot'),
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: MobileColors.liveRed,
                shape: BoxShape.circle,
                border: Border.all(
                  color: MobileColors.surface,
                  width: 1.2,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _MobileStatusToastOverlay extends ConsumerWidget {
  const _MobileStatusToastOverlay();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.watch(
      kromaControllerProvider.select((s) => s.statusToast),
    );
    if (toast == null) return const SizedBox.shrink();
    final bottomOffset = math.max(
      82.0 + MediaQuery.viewPaddingOf(context).bottom,
      MediaQuery.paddingOf(context).bottom + 12.0,
    );
    return Positioned(
      left: 20,
      right: 20,
      bottom: bottomOffset,
      child: IgnorePointer(
        child: Center(
          child: Container(
            key: const Key('mobile_status_toast'),
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 9,
            ),
            decoration: BoxDecoration(
              color: MobileColors.surfaceRaised.withValues(
                alpha: 0.96,
              ),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: MobileColors.hairlineStrong),
            ),
            child: Text(
              toast,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 12.5,
                color: MobileColors.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
