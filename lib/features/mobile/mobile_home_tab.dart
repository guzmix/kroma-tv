import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models/channel.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/account_sync_service.dart';
import '../../player/iptv_player_controller.dart';
import '../home/unified_home_view.dart';
import 'mobile_theme.dart';

class MobileHomeTab extends ConsumerStatefulWidget {
  final VoidCallback onOpenSearch;
  final ValueChanged<String>? onSearchChannel;
  final VoidCallback onOpenAccount;
  final VoidCallback onOpenSettings;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final ValueChanged<Channel> onSelectRecentChannel;
  final ValueChanged<VodItem> onResumeVod;
  final VoidCallback? onSeeAllSports;
  final VoidCallback onSeeAllMovies;
  final VoidCallback onSeeAllSeries;
  final VoidCallback onSeeAllTv;
  final bool autoLoad;

  const MobileHomeTab({
    super.key,
    required this.onOpenSearch,
    this.onSearchChannel,
    required this.onOpenAccount,
    required this.onOpenSettings,
    required this.onSelectMovie,
    required this.onSelectSeries,
    required this.onSelectRecentChannel,
    required this.onResumeVod,
    this.onSeeAllSports,
    required this.onSeeAllMovies,
    required this.onSeeAllSeries,
    required this.onSeeAllTv,
    this.autoLoad = true,
  });

  @override
  ConsumerState<MobileHomeTab> createState() => _MobileHomeTabState();
}

class _MobileHomeTabState extends ConsumerState<MobileHomeTab> {
  static const double _topBarContentHeight = 52.0;
  final ValueNotifier<double> _scrollProgress = ValueNotifier<double>(0.0);

  @override
  void dispose() {
    _scrollProgress.dispose();
    super.dispose();
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth == 0 &&
        notification.metrics.axis == Axis.vertical &&
        (notification is ScrollUpdateNotification ||
            notification is ScrollEndNotification)) {
      final next = (notification.metrics.pixels / 64.0).clamp(0.0, 1.0);
      if ((next - _scrollProgress.value).abs() > 0.005 ||
          (next == 0.0 && _scrollProgress.value != 0.0) ||
          (next == 1.0 && _scrollProgress.value != 1.0)) {
        _scrollProgress.value = next;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final isSignedIn = ref.watch(
      accountSyncProvider.select((s) => s.isSignedIn),
    );
    final statusBarHeight = MediaQuery.paddingOf(context).top;
    final topOverlayInset = statusBarHeight + _topBarContentHeight;

    return Stack(
      key: const Key('mobile_home_hero_stack'),
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: _handleScrollNotification,
          child: UnifiedHomeView(
            isMobile: true,
            autoLoad: widget.autoLoad,
            topOverlayInset: topOverlayInset,
            onPlayChannel: widget.onSelectRecentChannel,
            onSearchChannel: (query) {
              if (widget.onSearchChannel != null) {
                widget.onSearchChannel!(query);
              } else {
                widget.onOpenSearch();
              }
            },
            onSelectMovie: widget.onSelectMovie,
            onSelectSeries: widget.onSelectSeries,
            onResumeVod: widget.onResumeVod,
            onSeeAllSports: widget.onSeeAllSports ?? widget.onSeeAllTv,
            onSeeAllTv: widget.onSeeAllTv,
            onSeeAllMovies: widget.onSeeAllMovies,
            onSeeAllSeries: widget.onSeeAllSeries,
            onRefresh: () =>
                ref.read(kromaControllerProvider.notifier).reloadLibrary(),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _HomeTopBar(
            statusBarHeight: statusBarHeight,
            barHeight: _topBarContentHeight,
            scrollProgress: _scrollProgress,
            isSignedIn: isSignedIn,
            onOpenSearch: widget.onOpenSearch,
            onOpenAccount: widget.onOpenAccount,
            onOpenSettings: widget.onOpenSettings,
          ),
        ),
      ],
    );
  }
}

class _HomeTopBar extends StatelessWidget {
  final double statusBarHeight;
  final double barHeight;
  final ValueListenable<double> scrollProgress;
  final bool isSignedIn;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenAccount;
  final VoidCallback onOpenSettings;

  const _HomeTopBar({
    required this.statusBarHeight,
    required this.barHeight,
    required this.scrollProgress,
    required this.isSignedIn,
    required this.onOpenSearch,
    required this.onOpenAccount,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final totalHeight = statusBarHeight + barHeight;

    return SizedBox(
      key: const Key('mobile_home_top_bar'),
      height: totalHeight,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          ValueListenableBuilder<double>(
            valueListenable: scrollProgress,
            builder: (_, rawProgress, _) {
              final t = rawProgress.clamp(0.0, 1.0);
              final scrimOpacity = (1.0 - t).clamp(0.0, 1.0);
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  if (scrimOpacity > 0.01)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: totalHeight + 16.0,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          key: const Key('mobile_home_top_bar_scrim'),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: const [0.0, 0.55, 1.0],
                              colors: [
                                MobileColors.canvas.withValues(
                                  alpha: 0.86 * scrimOpacity,
                                ),
                                MobileColors.canvas.withValues(
                                  alpha: 0.58 * scrimOpacity,
                                ),
                                MobileColors.canvas.withValues(alpha: 0.0),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (t > 0.01)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          key: const Key('mobile_home_top_bar_scrolled'),
                          decoration: BoxDecoration(
                            color: MobileColors.canvas.withValues(
                              alpha: 0.94 * t,
                            ),
                            border: t > 0.02
                                ? Border(
                                    bottom: BorderSide(
                                      color: MobileColors.hairline.withValues(
                                        alpha: t,
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, statusBarHeight + 2, 8, 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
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
                  tooltip:
                      isSignedIn ? 'Cuenta sincronizada' : 'Iniciar sesión',
                  icon: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(
                        isSignedIn
                            ? Icons.account_circle_rounded
                            : Icons.account_circle_outlined,
                        color:
                            isSignedIn ? MobileColors.accent : MobileColors.ink,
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
          ),
        ],
      ),
    );
  }
}
