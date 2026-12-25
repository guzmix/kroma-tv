import 'dart:async';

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
      unawaited(ref.read(sportsScheduleProvider.notifier).ensureLoaded());
    } else if (tab == MobileNavTab.movies) {
      unawaited(ctrl.ensureMoviesLoaded(includeExplorerList: true));
    } else if (tab == MobileNavTab.series) {
      unawaited(ctrl.ensureSeriesLoaded(includeExplorerList: true));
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
        body: Stack(
          children: [
            IndexedStack(
              index: _activeTab.index,
              children: [
                MobileHomeTab(
                  onOpenSearch: _openSearch,
                  onOpenAccount: _openAccount,
                  onOpenSettings: _openSettings,
                  onSelectMovie: _openMovieDetail,
                  onSelectSeries: _openSeriesDetail,
                  onSelectRecentChannel: _openLiveChannel,
                  onResumeVod: _resumeVodDirectly,
                  onSeeAllMovies: () => _selectTab(MobileNavTab.movies),
                  onSeeAllSeries: () => _selectTab(MobileNavTab.series),
                  onSeeAllTv: () => _selectTab(MobileNavTab.liveTv),
                ),
                if (_visitedTabs.contains(MobileNavTab.sports))
                  SportsTabView(
                    isMobile: true,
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

class _MobileBottomNavBar extends StatelessWidget {
  final MobileNavTab activeTab;
  final ValueChanged<MobileNavTab> onSelect;

  const _MobileBottomNavBar({
    required this.activeTab,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: MobileColors.canvas,
        border: Border(
          top: BorderSide(color: MobileColors.hairline, width: 0.8),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 60,
          child: Row(
            children: [
              _NavItem(
                icon: Icons.home_outlined,
                activeIcon: Icons.home_rounded,
                label: 'Inicio',
                selected: activeTab == MobileNavTab.home,
                onTap: () => onSelect(MobileNavTab.home),
              ),
              _NavItem(
                icon: Icons.sports_soccer_outlined,
                activeIcon: Icons.sports_soccer_rounded,
                label: 'Deportes',
                selected: activeTab == MobileNavTab.sports,
                onTap: () => onSelect(MobileNavTab.sports),
              ),
              _NavItem(
                icon: Icons.live_tv_outlined,
                activeIcon: Icons.live_tv_rounded,
                label: 'TV',
                selected: activeTab == MobileNavTab.liveTv,
                emphasize: true,
                onTap: () => onSelect(MobileNavTab.liveTv),
              ),
              _NavItem(
                icon: Icons.movie_outlined,
                activeIcon: Icons.movie_rounded,
                label: 'Películas',
                selected: activeTab == MobileNavTab.movies,
                onTap: () => onSelect(MobileNavTab.movies),
              ),
              _NavItem(
                icon: Icons.video_library_outlined,
                activeIcon: Icons.video_library_rounded,
                label: 'Series',
                selected: activeTab == MobileNavTab.series,
                onTap: () => onSelect(MobileNavTab.series),
              ),
              _NavItem(
                icon: Icons.star_outline_rounded,
                activeIcon: Icons.star_rounded,
                label: 'Favoritos',
                selected: activeTab == MobileNavTab.favorites,
                onTap: () => onSelect(MobileNavTab.favorites),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final bool emphasize;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    this.emphasize = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected
        ? (emphasize ? MobileColors.accent : MobileColors.ink)
        : MobileColors.inkSecondary;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              selected ? activeIcon : icon,
              size: emphasize ? 25 : 23,
              color: color,
            ),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: color,
              ),
            ),
          ],
        ),
      ),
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
    return Positioned(
      left: 20,
      right: 20,
      bottom: 14,
      child: IgnorePointer(
        child: Center(
          child: Container(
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
