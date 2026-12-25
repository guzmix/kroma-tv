import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../data/db/app_database.dart';
import '../../data/models/channel.dart';
import '../../data/models/epg_program.dart';
import '../../data/services/cast_service.dart';
import '../../player/iptv_player_controller.dart';
import '../player_screen/widgets/audio_subtitle_dialog.dart';
import 'mobile_cast_sheet.dart';
import 'mobile_theme.dart';
import '../../core/utils/app_log.dart';

/// Controller exposed to [KromaMobileShell] so Back gestures and Home/Favorites
/// taps can coordinate Live TV browsing state cleanly.
class MobileLiveTvController {
  VoidCallback? _openChannelsView;
  bool Function()? _handleBack;
  bool _pendingShowPlayingChannel = false;

  void showPlayingChannel() {
    if (_openChannelsView != null) {
      _openChannelsView!.call();
    } else {
      _pendingShowPlayingChannel = true;
    }
  }

  bool handleBack() => _handleBack?.call() ?? false;
}

class MobileLiveTvTab extends ConsumerStatefulWidget {
  final MobileLiveTvController controller;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenFullscreen;

  const MobileLiveTvTab({
    super.key,
    required this.controller,
    required this.onOpenSearch,
    required this.onOpenFullscreen,
  });

  @override
  ConsumerState<MobileLiveTvTab> createState() => _MobileLiveTvTabState();
}

class _MobileLiveTvTabState extends ConsumerState<MobileLiveTvTab> {
  static const int _paneGroups = 0;
  static const int _paneChannels = 1;
  static const int _paneEpg = 2;

  static const double _miniSwipeDistanceThreshold = 56.0;
  static const double _miniSwipeVelocityThreshold = 500.0;

  /// Active horizontal pane: 0 = Grupos, 1 = Canales, 2 = Guía EPG (solo reproduciendo).
  int _activePaneIndex = _paneGroups;
  late final PageController _paneController;

  bool get _showingGroups => _activePaneIndex == _paneGroups;
  bool get _showEpgMode => _activePaneIndex == _paneEpg;

  /// Touch overlay visibility on the 16:9 portrait mini-player (isolated via ValueNotifier).
  final ValueNotifier<bool> _playerOverlayVisible = ValueNotifier<bool>(true);
  Timer? _overlayTimer;

  /// Live upward drag distance (0..96 px) on the 16:9 mini-player for YouTube-style fullscreen swipe.
  final ValueNotifier<double> _miniSwipeUpOffset = ValueNotifier<double>(0.0);
  double _miniDragAccumulator = 0.0;

  /// Cached vertical EPG for the currently playing channel, pre-grouped by calendar day.
  int? _epgLoadedChannelId;
  bool _loadingEpg = false;
  List<EpgProgram> _channelEpg = const [];
  Map<DateTime, List<EpgProgram>> _epgByDay = const {};
  List<DateTime> _epgDays = const [];
  int _selectedEpgDayIndex = 0;

  @override
  void initState() {
    super.initState();
    final hasPlaying = ref.read(kromaControllerProvider).playingChannel != null;
    if (widget.controller._pendingShowPlayingChannel || hasPlaying) {
      widget.controller._pendingShowPlayingChannel = false;
      _activePaneIndex = _paneChannels;
      _kickOverlayTimer();
    }
    _paneController = PageController(initialPage: _activePaneIndex);
    widget.controller._openChannelsView = () {
      if (!mounted) return;
      _goToPane(_paneChannels, animate: false);
      _kickOverlayTimer();
    };
    widget.controller._handleBack = _onBackPressed;
  }

  @override
  void dispose() {
    _overlayTimer?.cancel();
    _playerOverlayVisible.dispose();
    _miniSwipeUpOffset.dispose();
    _paneController.dispose();
    super.dispose();
  }

  void _goToPane(int targetPane, {bool animate = true}) {
    final playing = ref.read(kromaControllerProvider).playingChannel;
    final maxPane = playing != null ? _paneEpg : _paneChannels;
    final clamped = targetPane.clamp(_paneGroups, maxPane);

    if (_activePaneIndex != clamped) {
      setState(() => _activePaneIndex = clamped);
    }
    if (clamped == _paneEpg && playing != null) {
      unawaited(_loadChannelEpg(playing));
    }
    if (!_paneController.hasClients) return;
    final currentPage = _paneController.page?.round();
    if (currentPage == clamped) return;

    final duration = animate
        ? AppMotion.duration(context, const Duration(milliseconds: 240))
        : Duration.zero;
    if (duration == Duration.zero) {
      _paneController.jumpToPage(clamped);
    } else {
      unawaited(
        _paneController.animateToPage(
          clamped,
          duration: duration,
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  bool _onBackPressed() {
    final state = ref.read(kromaControllerProvider);
    if (state.playingChannel != null) {
      if (_showEpgMode) {
        _goToPane(_paneChannels);
        return true;
      }
      ref
          .read(kromaControllerProvider.notifier)
          .stopLivePlayback(showFeedback: false);
      return true;
    }
    if (!_showingGroups) {
      _goToPane(_paneGroups);
      return true;
    }
    return false;
  }

  void _kickOverlayTimer() {
    _overlayTimer?.cancel();
    if (!_playerOverlayVisible.value) {
      _playerOverlayVisible.value = true;
    }
    _overlayTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) _playerOverlayVisible.value = false;
    });
  }

  void _resetMiniSwipeUp() {
    _miniDragAccumulator = 0.0;
    if (_miniSwipeUpOffset.value != 0.0) {
      _miniSwipeUpOffset.value = 0.0;
    }
  }

  void _onMiniVerticalDragStart(DragStartDetails details) {
    _miniDragAccumulator = 0.0;
  }

  void _onMiniVerticalDragUpdate(DragUpdateDetails details) {
    _miniDragAccumulator =
        (_miniDragAccumulator + details.delta.dy).clamp(-96.0, 0.0);
    final upward = -_miniDragAccumulator;
    if (upward != _miniSwipeUpOffset.value) {
      _miniSwipeUpOffset.value = upward;
    }
  }

  void _onMiniVerticalDragEnd(DragEndDetails details) {
    final offset = _miniSwipeUpOffset.value;
    final velocityUp = -(details.primaryVelocity ?? 0.0);
    final shouldOpen = offset >= _miniSwipeDistanceThreshold ||
        (velocityUp >= _miniSwipeVelocityThreshold && offset >= 12.0);
    _resetMiniSwipeUp();
    if (shouldOpen) {
      HapticFeedback.lightImpact();
      widget.onOpenFullscreen();
    }
  }

  Future<void> _selectGroup(String groupKey) async {
    await ref.read(kromaControllerProvider.notifier).selectGroup(groupKey);
    if (!mounted) return;
    _goToPane(_paneChannels);
  }

  Future<void> _playChannel(Channel channel) async {
    if (_showingGroups) {
      _goToPane(_paneChannels, animate: false);
    }
    _kickOverlayTimer();
    await ref
        .read(kromaControllerProvider.notifier)
        .playChannel(channel, keepGuideOpen: true);
    if (_showEpgMode) {
      unawaited(_loadChannelEpg(channel, force: true));
    }
  }

  Future<void> _loadChannelEpg(Channel channel, {bool force = false}) async {
    if (!force && _epgLoadedChannelId == channel.id && _channelEpg.isNotEmpty) {
      return;
    }
    setState(() {
      _loadingEpg = true;
      _epgLoadedChannelId = channel.id;
    });
    try {
      final repo = ref.read(iptvRepositoryProvider);
      final programs = await repo.getVerticalEpgForChannel(channel);
      if (!mounted || _epgLoadedChannelId != channel.id) return;

      final byDay = <DateTime, List<EpgProgram>>{};
      for (final p in programs) {
        final d = p.startLocal;
        final dayKey = DateTime(d.year, d.month, d.day);
        (byDay[dayKey] ??= <EpgProgram>[]).add(p);
      }
      final days = byDay.keys.toList()..sort();
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      var todayIdx = days.indexWhere((d) => d == today);
      if (todayIdx < 0) todayIdx = 0;

      setState(() {
        _channelEpg = programs;
        _epgByDay = byDay;
        _epgDays = days;
        _selectedEpgDayIndex = todayIdx;
        _loadingEpg = false;
      });
    } catch (e, st) {
      AppLog.swallowed('lib/features/mobile/mobile_live_tv_tab.dart: swallowed error', e, st);
      if (!mounted) return;
      setState(() {
        _channelEpg = const [];
        _epgByDay = const {};
        _epgDays = const [];
        _selectedEpgDayIndex = 0;
        _loadingEpg = false;
      });
    }
  }

  void _toggleEpgMode(Channel channel) {
    _goToPane(_showEpgMode ? _paneChannels : _paneEpg);
  }

  @override
  Widget build(BuildContext context) {
    // Clamp pager back from EPG to Channels if playback stops externally.
    ref.listen<bool>(
      kromaControllerProvider.select((s) => s.playingChannel != null),
      (prev, isPlaying) {
        if (!isPlaying && _activePaneIndex > _paneChannels) {
          setState(() => _activePaneIndex = _paneChannels);
          if (_paneController.hasClients) {
            _paneController.jumpToPage(_paneChannels);
          }
        }
      },
    );

    // Fast-changing player state (buffering, play/pause, mute, error, resolution)
    // is isolated inside dedicated mini-player overlay ConsumerWidgets so channel
    // lists, EPG schedules, and the Video surface never rebuild on those updates.
    final live = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          playingChannel: s.playingChannel,
          playingChannelVariants: s.playingChannelVariants,
          groups: s.groups,
          selectedGroupKey: s.selectedGroupKey,
          visibleChannels: s.visibleChannels,
          playlists: s.playlists,
          activePlaylistId: s.activePlaylistId,
          nowPlayingEpg: s.nowPlayingEpg,
        ),
      ),
    );
    final state = ref.read(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final playing = live.playingChannel;

    // Auto-reload EPG if user zaps to a different channel while EPG mode is open
    if (playing != null &&
        _showEpgMode &&
        _epgLoadedChannelId != playing.id &&
        !_loadingEpg) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            ref.read(kromaControllerProvider).playingChannel?.id ==
                playing.id) {
          _loadChannelEpg(playing, force: true);
        }
      });
    }

    final pages = <Widget>[
      _buildGroupsDirectory(state, ctrl),
      _buildChannelsList(state, ctrl, playingChannel: playing),
      if (playing != null) _buildChannelEpgPane(playing),
    ];

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          if (playing != null)
            _buildMiniPlayerHeader(context, state, ctrl, playing)
          else
            _LiveTopBar(onOpenSearch: widget.onOpenSearch),
          Expanded(
            child: PageView(
              key: const Key('mobile_live_tv_pager'),
              controller: _paneController,
              physics: const ClampingScrollPhysics(),
              onPageChanged: (index) {
                if (_activePaneIndex != index) {
                  HapticFeedback.selectionClick();
                  setState(() => _activePaneIndex = index);
                }
                if (index == _paneEpg && playing != null) {
                  unawaited(_loadChannelEpg(playing));
                }
              },
              children: pages,
            ),
          ),
        ],
      ),
    );
  }

  // ---- State A: Groups directory (Screenshot 2) ----

  Widget _buildGroupsDirectory(KromaAppState state, KromaController ctrl) {
    final favGroup = state.groups
        .where((g) => g.key == AppConstants.groupFavorites)
        .firstOrNull;
    final recentsGroup = state.groups
        .where((g) => g.key == AppConstants.groupRecents)
        .firstOrNull;
    final allGroup = state.groups
        .where((g) => g.key == AppConstants.groupAll)
        .firstOrNull;
    final providerGroups = state.groups.where((g) => !g.isVirtual).toList();

    final activePlaylistName = state.activePlaylistId == null
        ? (state.playlists.length == 1
            ? state.playlists.first.name
            : 'Todas las listas')
        : (state.playlists
                .where((p) => p.id == state.activePlaylistId)
                .firstOrNull
                ?.name ??
            'Lista');

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top pill: "Grupos >"
                InkWell(
                  onTap: () => _selectGroup(
                    state.selectedGroupKey.isNotEmpty
                        ? state.selectedGroupKey
                        : AppConstants.groupAll,
                  ),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 13,
                    ),
                    decoration: BoxDecoration(
                      color: MobileColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: MobileColors.hairline),
                    ),
                    child: Row(
                      children: [
                        const Text(
                          'Grupos',
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: MobileColors.ink,
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: MobileColors.inkSecondary,
                        ),
                        const Spacer(),
                        if (allGroup != null)
                          _CountPill(count: allGroup.channelCount),
                      ],
                    ),
                  ),
                ),

                // Optional playlist switcher pills if multiple playlists exist
                if (state.playlists.length > 1) ...[
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _QuickPillChip(
                          label: 'Todas',
                          selected: state.activePlaylistId == null,
                          onTap: () => ctrl.selectPlaylist(null),
                        ),
                        const SizedBox(width: 8),
                        for (final pl in state.playlists) ...[
                          _QuickPillChip(
                            label: pl.name,
                            selected: state.activePlaylistId == pl.id,
                            onTap: () => ctrl.selectPlaylist(pl.id),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 18),

                // "Mis grupos" section divider
                const _SectionDividerPill(
                  icon: Icons.bookmarks_outlined,
                  label: 'Mis grupos',
                ),
                const SizedBox(height: 8),

                _VirtualGroupRow(
                  icon: Icons.star_outline_rounded,
                  label: 'Favoritos',
                  count: favGroup?.channelCount ?? 0,
                  selected:
                      state.selectedGroupKey == AppConstants.groupFavorites,
                  onTap: () => _selectGroup(AppConstants.groupFavorites),
                ),
                _VirtualGroupRow(
                  icon: Icons.history_rounded,
                  label: 'Recientes',
                  count: recentsGroup?.channelCount ?? 0,
                  selected: state.selectedGroupKey == AppConstants.groupRecents,
                  onTap: () => _selectGroup(AppConstants.groupRecents),
                ),
                _VirtualGroupRow(
                  icon: Icons.grid_view_rounded,
                  label: 'Todos los canales',
                  count: allGroup?.channelCount ?? 0,
                  selected: state.selectedGroupKey == AppConstants.groupAll,
                  onTap: () => _selectGroup(AppConstants.groupAll),
                ),

                const SizedBox(height: 16),

                // Playlist groups divider
                _SectionDividerPill(label: activePlaylistName),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
        if (providerGroups.isEmpty)
          const SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 28, 16, 24),
            sliver: SliverToBoxAdapter(
              child: Text(
                'No hay grupos de canales cargados.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13.5,
                  color: MobileColors.inkSecondary,
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            sliver: SliverList.builder(
              itemCount: providerGroups.length,
              itemBuilder: (_, index) {
                final group = providerGroups[index];
                final isSelected = group.key == state.selectedGroupKey;
                return InkWell(
                  onTap: () => _selectGroup(group.key),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            group.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 15,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                              color: isSelected
                                  ? MobileColors.ink
                                  : MobileColors.inkSecondary,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          '${group.channelCount}',
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 12,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: isSelected
                                ? MobileColors.accent
                                : MobileColors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  // ---- State B: Channels list in a group (Screenshot 3 & bottom of Screenshot 4) ----

  Widget _buildChannelsList(
    KromaAppState state,
    KromaController ctrl, {
    required Channel? playingChannel,
  }) {
    final activeGroup = state.groups
        .where((g) => g.key == state.selectedGroupKey)
        .firstOrNull;
    final groupTitle = activeGroup?.title ?? 'Todos los canales';
    final channels = state.visibleChannels;

    return Column(
      children: [
        // Group header pill bar: "<  02 · DEPORTES · FAVORITOS  [39]"
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: InkWell(
            onTap: () => _goToPane(_paneGroups),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                color: MobileColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: MobileColors.hairline),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.chevron_left_rounded,
                    size: 22,
                    color: MobileColors.ink,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      groupTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        color: MobileColors.ink,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _CountPill(count: channels.length),
                ],
              ),
            ),
          ),
        ),

        Expanded(
          child: channels.isEmpty
              ? MobileEmptyState(
                  icon: Icons.tv_off_rounded,
                  title: 'Sin canales en este grupo',
                  message:
                      'Vuelve a Grupos para elegir otra categoría o añade favoritos.',
                  actionLabel: 'Ver grupos',
                  onAction: () => _goToPane(_paneGroups),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 12, 24),
                  itemCount: channels.length,
                  itemExtent: 64,
                  itemBuilder: (_, index) {
                    final channel = channels[index];
                    final isPlaying = playingChannel?.id == channel.id;
                    final liveProg = AppDatabase.lookupLiveProgram(
                      channel,
                      state.nowPlayingEpg,
                    );

                    return InkWell(
                      onTap: () => _playChannel(channel),
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            ChannelLogoTile(
                              logoUrl: channel.logoUrl,
                              channelName: channel.name,
                              width: 66,
                              height: 44,
                              borderRadius: 8,
                              highlighted: isPlaying,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    channel.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: AppFonts.sans,
                                      fontSize: 14.5,
                                      fontWeight: isPlaying
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      color: isPlaying
                                          ? MobileColors.accent
                                          : MobileColors.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    liveProg?.title ?? 'Sin información',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: AppFonts.sans,
                                      fontSize: 12.5,
                                      color: MobileColors.inkSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => ctrl.toggleFavorite(channel),
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                channel.isFavorite
                                    ? Icons.star_rounded
                                    : Icons.star_outline_rounded,
                                size: 20,
                                color: channel.isFavorite
                                    ? MobileColors.accent
                                    : MobileColors.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ---- State C: Pinned 16:9 Portrait Mini-Player + Channel Strip + Swipeable Pane Indicator ----

  Widget _buildMiniPlayerHeader(
    BuildContext context,
    KromaAppState state,
    KromaController ctrl,
    Channel playing,
  ) {
    final liveProg = AppDatabase.lookupLiveProgram(
      playing,
      state.nowPlayingEpg,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top 16:9 pinned portrait video player with YouTube-style swipe-up to fullscreen
        AspectRatio(
          aspectRatio: 16 / 9,
          child: GestureDetector(
            key: const Key('mobile_live_mini_player_surface'),
            onTap: () {
              if (_playerOverlayVisible.value) {
                _overlayTimer?.cancel();
                _playerOverlayVisible.value = false;
              } else {
                _kickOverlayTimer();
              }
            },
            onDoubleTap: widget.onOpenFullscreen,
            onVerticalDragStart: _onMiniVerticalDragStart,
            onVerticalDragUpdate: _onMiniVerticalDragUpdate,
            onVerticalDragEnd: _onMiniVerticalDragEnd,
            onVerticalDragCancel: _resetMiniSwipeUp,
            child: ClipRect(
              child: Container(
                color: Colors.black,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ValueListenableBuilder<double>(
                      valueListenable: _miniSwipeUpOffset,
                      child: RepaintBoundary(
                        child: ctrl.hasVideoController
                            ? Video(
                                controller: ctrl.videoController,
                                controls: NoVideoControls,
                                fill: Colors.black,
                              )
                            : const ColoredBox(color: Colors.black),
                      ),
                      builder: (context, offset, videoChild) {
                        if (offset <= 0.0 ||
                            MediaQuery.disableAnimationsOf(context)) {
                          return videoChild!;
                        }
                        final progress = (offset / 72.0).clamp(0.0, 1.0);
                        return Transform.translate(
                          offset: Offset(0, -offset * 0.14),
                          child: Transform.scale(
                            scale: 1.0 + progress * 0.025,
                            child: videoChild!,
                          ),
                        );
                      },
                    ),
                    const _MobileLiveBufferingOverlay(),
                    const _MobileLiveErrorOverlay(),
                    // Minimal touch controls overlay (isolated via ValueListenableBuilder + Consumer)
                    ValueListenableBuilder<bool>(
                      valueListenable: _playerOverlayVisible,
                      builder: (context, visible, _) => RepaintBoundary(
                        child: AnimatedOpacity(
                          opacity: visible ? 1.0 : 0.0,
                          duration: AppMotion.duration(
                            context,
                            const Duration(milliseconds: 180),
                          ),
                          child: IgnorePointer(
                            ignoring: !visible,
                            child: _MobileLivePlayerControlsOverlay(
                              playing: playing,
                              liveProg: liveProg,
                              variants: state.playingChannelVariants,
                              onClose: () {
                                if (_activePaneIndex > _paneChannels) {
                                  _goToPane(_paneChannels, animate: false);
                                }
                                ctrl.stopLivePlayback(showFeedback: false);
                              },
                              onShowVariants: () => _showVariantsSheet(
                                context,
                                state.playingChannelVariants,
                                playing,
                              ),
                              onKickOverlay: _kickOverlayTimer,
                              onOpenFullscreen: widget.onOpenFullscreen,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Live swipe-up hint pill (isolated via ValueNotifier, zero parent rebuilds)
                    ValueListenableBuilder<double>(
                      valueListenable: _miniSwipeUpOffset,
                      builder: (context, offset, _) {
                        if (offset <= 6.0) return const SizedBox.shrink();
                        final progress =
                            (offset / _miniSwipeDistanceThreshold)
                                .clamp(0.0, 1.0);
                        final ready = offset >= _miniSwipeDistanceThreshold;
                        return IgnorePointer(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Opacity(
                                opacity: progress,
                                child: Container(
                                  key: const Key(
                                    'mobile_live_swipe_up_hint',
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: MobileColors.surface
                                        .withValues(alpha: 0.92),
                                    borderRadius:
                                        BorderRadius.circular(AppRadii.pill),
                                    border: Border.all(
                                      color: ready
                                          ? MobileColors.accent
                                              .withValues(alpha: 0.75)
                                          : MobileColors.hairlineStrong,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.keyboard_arrow_up_rounded,
                                        size: 16,
                                        color: ready
                                            ? MobileColors.accent
                                            : MobileColors.ink,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        'Pantalla completa',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontFamily: AppFonts.sans,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: ready
                                              ? MobileColors.accent
                                              : MobileColors.ink,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // Channel info strip + EPG / Channels pill toggle
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          color: MobileColors.canvas,
          child: Row(
            children: [
              ChannelLogoTile(
                logoUrl: playing.logoUrl,
                channelName: playing.name,
                width: 54,
                height: 36,
                borderRadius: 7,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      playing.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: MobileColors.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      liveProg?.title ?? 'Sin información',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 12,
                        color: MobileColors.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _EpgListToggleSwitch(
                showEpg: _showEpgMode,
                onToggle: () => _toggleEpgMode(playing),
              ),
            ],
          ),
        ),

        // Subtle 3-pane navigation strip signaling swipeable Grupos ↔ Canales ↔ Guía EPG flow
        _LivePaneIndicatorBar(
          activeIndex: _activePaneIndex,
          onSelect: _goToPane,
        ),
      ],
    );
  }

  // ---- Screenshot 5: Vertical EPG schedule for the active channel ----

  Widget _buildChannelEpgPane(Channel channel) {
    if (_loadingEpg) {
      return const Center(
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: MobileColors.accent,
        ),
      );
    }

    final now = DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;
    final activeDay = _epgDays.isNotEmpty
        ? _epgDays[_selectedEpgDayIndex.clamp(0, _epgDays.length - 1)]
        : DateTime(now.year, now.month, now.day);

    final dayPrograms = _epgByDay[activeDay] ?? const <EpgProgram>[];

    final canPrevDay = _selectedEpgDayIndex > 0;
    final canNextDay = _selectedEpgDayIndex < _epgDays.length - 1;

    return Column(
      children: [
        // Date selector pill bar: "<  sábado, 19/12  >"
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: MobileColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: MobileColors.hairline),
            ),
            child: Row(
              children: [
                IconButton(
                  onPressed: canPrevDay
                      ? () => setState(() => _selectedEpgDayIndex--)
                      : null,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.chevron_left_rounded,
                    color: canPrevDay
                        ? MobileColors.ink
                        : MobileColors.inkMuted,
                  ),
                ),
                Expanded(
                  child: Text(
                    _formatSpanishDay(activeDay),
                    style: const TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                      color: MobileColors.ink,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: canNextDay
                      ? () => setState(() => _selectedEpgDayIndex++)
                      : null,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.chevron_right_rounded,
                    color: canNextDay
                        ? MobileColors.ink
                        : MobileColors.inkMuted,
                  ),
                ),
              ],
            ),
          ),
        ),

        Expanded(
          child: dayPrograms.isEmpty
              ? const Center(
                  child: Text(
                    'Sin información',
                    style: TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: MobileColors.inkSecondary,
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: dayPrograms.length,
                  separatorBuilder: (_, _) => const Divider(
                    height: 1,
                    color: MobileColors.hairline,
                  ),
                  itemBuilder: (_, index) {
                    final prog = dayPrograms[index];
                    final isLive = prog.isLiveAtMs(nowMs);
                    final isPast = prog.isPastAtMs(nowMs);

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 96,
                            child: Text(
                              prog.timeRangeLabel,
                              style: TextStyle(
                                fontFamily: AppFonts.sans,
                                fontSize: 12.5,
                                fontWeight:
                                    isLive ? FontWeight.w600 : FontWeight.w400,
                                color: isLive
                                    ? MobileColors.accent
                                    : (isPast
                                        ? MobileColors.inkMuted
                                        : MobileColors.inkSecondary),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    if (isLive) ...[
                                      Container(
                                        width: 7,
                                        height: 7,
                                        margin: const EdgeInsets.only(right: 6),
                                        decoration: const BoxDecoration(
                                          color: MobileColors.liveRed,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ],
                                    Expanded(
                                      child: Text(
                                        prog.title,
                                        style: TextStyle(
                                          fontFamily: AppFonts.sans,
                                          fontSize: 14,
                                          fontWeight: isLive
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                          color: isLive
                                              ? MobileColors.ink
                                              : (isPast
                                                  ? MobileColors.inkMuted
                                                  : MobileColors.ink
                                                      .withValues(alpha: 0.9)),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (prog.description != null &&
                                    prog.description!.trim().isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    prog.description!.trim(),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: AppFonts.sans,
                                      fontSize: 12,
                                      color: MobileColors.inkSecondary,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                                if (isLive) ...[
                                  const SizedBox(height: 8),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(3),
                                    child: LinearProgressIndicator(
                                      value: prog.progressAt(now),
                                      minHeight: 3,
                                      backgroundColor:
                                          MobileColors.surfaceRaised,
                                      valueColor: const AlwaysStoppedAnimation(
                                        MobileColors.accent,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _showVariantsSheet(
    BuildContext context,
    List<Channel> variants,
    Channel current,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: MobileColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(18, 16, 18, 10),
              child: Text(
                'Cambiar señal del canal',
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: MobileColors.ink,
                ),
              ),
            ),
            for (final v in variants)
              ListTile(
                leading: Icon(
                  v.id == current.id
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: v.id == current.id
                      ? MobileColors.accent
                      : MobileColors.inkSecondary,
                ),
                title: Text(
                  v.name,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 14,
                    fontWeight:
                        v.id == current.id ? FontWeight.w600 : FontWeight.w400,
                    color: MobileColors.ink,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _playChannel(v);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  static String _formatSpanishDay(DateTime d) {
    const weekdays = [
      'lunes',
      'martes',
      'miércoles',
      'jueves',
      'viernes',
      'sábado',
      'domingo',
    ];
    final wd = weekdays[(d.weekday - 1).clamp(0, 6)];
    final dd = d.day.toString().padLeft(2, '0');
    final mm = d.month.toString().padLeft(2, '0');
    return '$wd, $dd/$mm';
  }
}

class _LiveTopBar extends StatelessWidget {
  final VoidCallback onOpenSearch;
  const _LiveTopBar({required this.onOpenSearch});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              'Televisión en vivo',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: MobileColors.ink,
              ),
            ),
          ),
          IconButton(
            onPressed: onOpenSearch,
            tooltip: 'Buscar canal',
            icon: const Icon(
              Icons.search_rounded,
              color: MobileColors.ink,
              size: 24,
            ),
          ),
        ],
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  final int count;
  const _CountPill({required this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: MobileColors.surfaceRaised,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '$count',
        style: const TextStyle(
          fontFamily: AppFonts.sans,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: MobileColors.inkSecondary,
        ),
      ),
    );
  }
}

class _QuickPillChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _QuickPillChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? MobileColors.ink : MobileColors.surfaceRaised,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: selected ? MobileColors.canvas : MobileColors.inkSecondary,
          ),
        ),
      ),
    );
  }
}

class _SectionDividerPill extends StatelessWidget {
  final IconData? icon;
  final String label;

  const _SectionDividerPill({this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: MobileColors.canvas,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: MobileColors.hairlineStrong),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: MobileColors.ink),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: MobileColors.ink,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Divider(color: MobileColors.hairlineStrong, height: 1),
        ),
      ],
    );
  }
}

class _VirtualGroupRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  const _VirtualGroupRow({
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color: selected ? MobileColors.accent : MobileColors.inkSecondary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 15,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color:
                      selected ? MobileColors.ink : MobileColors.inkSecondary,
                ),
              ),
            ),
            Text(
              '$count',
              style: const TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 12,
                color: MobileColors.inkMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Custom pill switch matching Screenshots 4 & 5 to toggle between
/// the Channel List and the Channel EPG guide below the portrait player.
class _EpgListToggleSwitch extends StatelessWidget {
  final bool showEpg;
  final VoidCallback onToggle;

  const _EpgListToggleSwitch({
    required this.showEpg,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onToggle,
      behavior: HitTestBehavior.opaque,
      child: Tooltip(
        message: showEpg ? 'Ver canales de la lista' : 'Ver guía EPG',
        child: AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 180),
          ),
          width: 60,
          height: 32,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: MobileColors.surfaceRaised,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: showEpg
                  ? MobileColors.ink.withValues(alpha: 0.45)
                  : MobileColors.hairlineStrong,
            ),
          ),
          child: AnimatedAlign(
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 180),
            ),
            curve: Curves.easeOutCubic,
            alignment: showEpg ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: showEpg ? MobileColors.ink : MobileColors.inkMuted,
                shape: BoxShape.circle,
              ),
              child: Icon(
                showEpg
                    ? Icons.calendar_view_day_rounded
                    : Icons.format_list_bulleted_rounded,
                size: 16,
                color: showEpg ? MobileColors.canvas : MobileColors.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LivePaneIndicatorBar extends StatelessWidget {
  final int activeIndex;
  final ValueChanged<int> onSelect;

  const _LivePaneIndicatorBar({
    required this.activeIndex,
    required this.onSelect,
  });

  static const _labels = ['Grupos', 'Canales', 'Guía EPG'];

  @override
  Widget build(BuildContext context) {
    final animDuration = AppMotion.duration(
      context,
      const Duration(milliseconds: 200),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      decoration: const BoxDecoration(
        color: MobileColors.canvas,
        border: Border(
          bottom: BorderSide(color: MobileColors.hairline, width: 0.8),
        ),
      ),
      child: Row(
        children: [
          for (var i = 0; i < _labels.length; i++)
            Expanded(
              child: InkWell(
                key: Key('mobile_live_pane_tab_$i'),
                onTap: () => onSelect(i),
                borderRadius: BorderRadius.circular(AppRadii.sm),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _labels[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 12,
                          fontWeight: activeIndex == i
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: activeIndex == i
                              ? MobileColors.accent
                              : MobileColors.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 5),
                      AnimatedContainer(
                        duration: animDuration,
                        curve: Curves.easeOutCubic,
                        height: 2,
                        width: activeIndex == i ? 28 : 0,
                        decoration: BoxDecoration(
                          color: MobileColors.accent,
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MiniPlayerIconBtn extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color color;

  const _MiniPlayerIconBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color = MobileColors.ink,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon, size: 21, color: color),
    );
  }
}

class _MobileLiveBufferingOverlay extends ConsumerWidget {
  const _MobileLiveBufferingOverlay();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isBuffering = ref.watch(
      kromaControllerProvider.select((s) => s.isBuffering),
    );
    if (!isBuffering) return const SizedBox.shrink();
    return const Center(
      child: CircularProgressIndicator(
        strokeWidth: 2.2,
        color: MobileColors.ink,
      ),
    );
  }
}

class _MobileLiveErrorOverlay extends ConsumerWidget {
  const _MobileLiveErrorOverlay();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final errorMessage = ref.watch(
      kromaControllerProvider.select((s) => s.errorMessage),
    );
    if (errorMessage == null) return const SizedBox.shrink();
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 20),
        padding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 10,
        ),
        decoration: BoxDecoration(
          color: Colors.black87,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              size: 18,
              color: MobileColors.liveRed,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                errorMessage,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 12,
                  color: MobileColors.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileLivePlayerControlsOverlay extends ConsumerWidget {
  final Channel playing;
  final EpgProgram? liveProg;
  final List<Channel> variants;
  final VoidCallback onClose;
  final VoidCallback onShowVariants;
  final VoidCallback onKickOverlay;
  final VoidCallback onOpenFullscreen;

  const _MobileLivePlayerControlsOverlay({
    required this.playing,
    required this.liveProg,
    required this.variants,
    required this.onClose,
    required this.onShowVariants,
    required this.onKickOverlay,
    required this.onOpenFullscreen,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overlay = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          isBuffering: s.isBuffering,
          isPlaying: s.isPlaying,
          isMuted: s.isMuted,
          resolutionBadge: s.streamMetrics.resolutionBadge,
        ),
      ),
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x99000000),
            Color(0x00000000),
            Color(0xB3000000),
          ],
          stops: [0.0, 0.45, 1.0],
        ),
      ),
      padding: const EdgeInsets.all(6),
      child: Column(
        children: [
          Row(
            children: [
              _MiniPlayerIconBtn(
                icon: Icons.close_rounded,
                tooltip: 'Cerrar reproductor',
                onTap: onClose,
              ),
              const Spacer(),
              if (variants.length > 1)
                _MiniPlayerIconBtn(
                  icon: Icons.hd_outlined,
                  tooltip: 'Cambiar calidad / señal',
                  onTap: onShowVariants,
                ),
              Consumer(
                builder: (_, ref, _) {
                  final castConnected = ref.watch(
                    castControllerProvider.select((s) => s.isConnected),
                  );
                  return _MiniPlayerIconBtn(
                    icon: castConnected
                        ? Icons.cast_connected_rounded
                        : Icons.cast_rounded,
                    color: castConnected
                        ? MobileColors.accent
                        : MobileColors.ink,
                    tooltip: 'Enviar por Google Cast',
                    onTap: () {
                      onKickOverlay();
                      MobileCastSheet.show(
                        context,
                        currentMedia: CastController.fromChannel(
                          playing,
                          program: liveProg,
                        ),
                      );
                    },
                  );
                },
              ),
              _MiniPlayerIconBtn(
                icon: Icons.subtitles_outlined,
                tooltip: 'Audio y subtítulos',
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => const AudioSubtitleDialog(),
                ),
              ),
              _MiniPlayerIconBtn(
                icon: overlay.isMuted
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                tooltip: 'Silenciar',
                onTap: () {
                  ctrl.toggleMute();
                  onKickOverlay();
                },
              ),
            ],
          ),
          const Spacer(),
          if (!overlay.isBuffering)
            GestureDetector(
              onTap: () {
                ctrl.togglePlayPause();
                onKickOverlay();
              },
              child: Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: Colors.black54,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: MobileColors.hairlineStrong,
                  ),
                ),
                child: Icon(
                  overlay.isPlaying
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  color: MobileColors.ink,
                  size: 28,
                ),
              ),
            ),
          const Spacer(),
          Row(
            children: [
              const SizedBox(width: 6),
              Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  color: MobileColors.liveRed,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              const Text(
                'En directo',
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: MobileColors.ink,
                ),
              ),
              if (overlay.resolutionBadge.isNotEmpty) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: MobileColors.hairlineStrong,
                    ),
                  ),
                  child: Text(
                    overlay.resolutionBadge,
                    style: const TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: MobileColors.ink,
                    ),
                  ),
                ),
              ],
              const Spacer(),
              _MiniPlayerIconBtn(
                icon: Icons.fullscreen_rounded,
                tooltip: 'Pantalla completa horizontal',
                onTap: onOpenFullscreen,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
