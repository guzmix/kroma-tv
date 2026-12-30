import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/platform_capabilities.dart';
import '../../data/db/app_database.dart';
import '../../data/models/subtitle_settings.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/cast_service.dart';
import '../../player/iptv_player_controller.dart';
import '../../player/osd_auto_hide.dart';
import '../player_screen/widgets/audio_subtitle_dialog.dart';
import '../player_screen/widgets/vod_segment_overlay.dart';
import 'mobile_cast_sheet.dart';
import 'mobile_theme.dart';

/// Dedicated landscape fullscreen video player for both Live TV and VOD
/// (Movies & Series). Automatically rotates to landscape on entry and
/// restores portrait orientation cleanly on exit.
class MobileFullscreenPlayerScreen extends ConsumerStatefulWidget {
  final bool stopVodOnExit;
  final ValueChanged<EdgeInsets>? debugOnSubtitlePaddingApplied;

  const MobileFullscreenPlayerScreen({
    super.key,
    this.stopVodOnExit = true,
    this.debugOnSubtitlePaddingApplied,
  });

  static Future<void> open(
    BuildContext context, {
    bool stopVodOnExit = true,
  }) async {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => MobileFullscreenPlayerScreen(
          stopVodOnExit: stopVodOnExit,
        ),
        transitionDuration:
            reduceMotion ? Duration.zero : const Duration(milliseconds: 240),
        reverseTransitionDuration:
            reduceMotion ? Duration.zero : const Duration(milliseconds: 200),
        transitionsBuilder: (context, anim, _, child) {
          if (reduceMotion || MediaQuery.disableAnimationsOf(context)) {
            return child;
          }
          final curved = CurvedAnimation(
            parent: anim,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.05),
                end: Offset.zero,
              ).animate(curved),
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
                child: child,
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  ConsumerState<MobileFullscreenPlayerScreen> createState() =>
      _MobileFullscreenPlayerScreenState();
}

class _MobileFullscreenPlayerScreenState
    extends ConsumerState<MobileFullscreenPlayerScreen> {
  static const double _dismissDistanceThreshold = 72.0;
  static const double _dismissVelocityThreshold = 550.0;

  late final OsdAutoHideController _osdAutoHide = OsdAutoHideController(
    onBeforeHide: () => mounted,
  );
  ValueNotifier<bool> get _osdVisible => _osdAutoHide.visible;
  final GlobalKey<VideoState> _videoKey = GlobalKey<VideoState>();
  bool _isLocked = false;
  bool _isScrubbing = false;
  bool _isExiting = false;

  /// Live downward drag offset (0..180 px) for swipe-down dismiss gesture.
  final ValueNotifier<double> _dismissDragOffset = ValueNotifier<double>(0.0);
  double _dragDownAccumulator = 0.0;

  void _syncSubtitlePadding() {
    if (!mounted) return;
    final s = ref.read(kromaControllerProvider);
    final next = s.subtitleSettings.effectivePadding(
      isVod: s.playingVod != null,
      osdVisible: _osdVisible.value && !_isLocked,
      osdBottomClearance: SubtitleSettings.mobileOsdBottomClearance,
    );
    _videoKey.currentState?.setSubtitleViewPadding(next);
    widget.debugOnSubtitlePaddingApplied?.call(next);
  }

  @override
  void initState() {
    super.initState();
    unawaited(PlatformCapabilities.enterMobileLandscapeFullscreen());
    _osdVisible.addListener(_syncSubtitlePadding);
    _kickOsdTimer(force: true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncSubtitlePadding());
  }

  @override
  void dispose() {
    _osdVisible.removeListener(_syncSubtitlePadding);
    _dismissDragOffset.dispose();
    _osdAutoHide.dispose();
    unawaited(PlatformCapabilities.enterMobilePortraitMode());
    super.dispose();
  }

  void _kickOsdTimer({bool force = false}) {
    _osdAutoHide.kick(force: force);
  }

  void _onScrubStart() {
    _isScrubbing = true;
    _resetDismissDrag();
    _osdAutoHide.beginScrub();
  }

  void _onScrubEnd() {
    _isScrubbing = false;
    _osdAutoHide.endScrub();
  }

  void _toggleOsd() {
    if (_osdVisible.value) {
      _osdAutoHide.hide();
    } else {
      _kickOsdTimer(force: true);
    }
  }

  void _resetDismissDrag() {
    _dragDownAccumulator = 0.0;
    if (_dismissDragOffset.value != 0.0) {
      _dismissDragOffset.value = 0.0;
    }
  }

  void _onVerticalDragStart(DragStartDetails details) {
    if (_isScrubbing || _isExiting) return;
    _dragDownAccumulator = 0.0;
    if (_isLocked) {
      _kickOsdTimer(force: true);
    }
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_isScrubbing || _isExiting) return;
    if (_isLocked) {
      if (details.delta.dy > 4.0) {
        _kickOsdTimer(force: true);
      }
      return;
    }
    _dragDownAccumulator =
        (_dragDownAccumulator + details.delta.dy).clamp(0.0, 180.0);
    if (_dragDownAccumulator != _dismissDragOffset.value) {
      _dismissDragOffset.value = _dragDownAccumulator;
    }
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_isScrubbing || _isExiting) {
      _resetDismissDrag();
      return;
    }
    if (_isLocked) {
      _kickOsdTimer(force: true);
      _resetDismissDrag();
      return;
    }
    final offset = _dismissDragOffset.value;
    final velocityDown = details.primaryVelocity ?? 0.0;
    final shouldExit = offset >= _dismissDistanceThreshold ||
        (velocityDown >= _dismissVelocityThreshold && offset >= 16.0);
    _resetDismissDrag();
    if (shouldExit) {
      HapticFeedback.lightImpact();
      unawaited(_exitPlayer());
    }
  }

  Future<void> _exitPlayer() async {
    if (_isExiting) return;
    _isExiting = true;
    final state = ref.read(kromaControllerProvider);
    if (widget.stopVodOnExit && state.playingVod != null) {
      await ref.read(kromaControllerProvider.notifier).exitVodToCatalog();
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final playerState = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          playingVod: s.playingVod,
          playingChannel: s.playingChannel,
          liveProgram: s.playingChannel != null
              ? AppDatabase.lookupLiveProgram(
                  s.playingChannel!,
                  s.nowPlayingEpg,
                )
              : null,
          isPlaying: s.isPlaying,
          isMuted: s.isMuted,
          subtitleSettings: s.subtitleSettings,
        ),
      ),
    );
    ref.listen<({EdgeInsets padding, bool isVod})>(
      kromaControllerProvider.select(
        (s) => (
          padding: s.subtitleSettings.padding,
          isVod: s.playingVod != null,
        ),
      ),
      (previous, next) {
        if (previous != next) {
          _syncSubtitlePadding();
        }
      },
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final isVod = playerState.playingVod != null;
    final channel = playerState.playingChannel;
    final vod = playerState.playingVod;
    final liveProg = playerState.liveProgram;

    final title = isVod
        ? (vod!.contentType == MediaContentType.series
            ? '${vod.seriesName ?? vod.cleanTitle} · ${vod.episodeCode}'
            : vod.cleanTitle)
        : (channel?.name ?? 'KromaTV');

    final subtitle = isVod
        ? (vod!.contentType == MediaContentType.series ? vod.cleanTitle : null)
        : liveProg?.title;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isLocked) {
          _kickOsdTimer(force: true);
          return;
        }
        _exitPlayer();
      },
      child: Scaffold(
        backgroundColor: MobileColors.canvas,
        body: GestureDetector(
          key: const Key('mobile_fullscreen_gesture_surface'),
          onTap: _toggleOsd,
          onVerticalDragStart: _onVerticalDragStart,
          onVerticalDragUpdate: _onVerticalDragUpdate,
          onVerticalDragEnd: _onVerticalDragEnd,
          onVerticalDragCancel: _resetDismissDrag,
          behavior: HitTestBehavior.opaque,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Native libmpv video surface (isolated from OSD / scrub / 1s ticks & drag rebuilds)
              ValueListenableBuilder<double>(
                valueListenable: _dismissDragOffset,
                child: RepaintBoundary(
                  child: ctrl.hasVideoController
                      ? Video(
                          key: _videoKey,
                          controller: ctrl.videoController,
                          controls: NoVideoControls,
                          fill: Colors.black,
                          subtitleViewConfiguration: playerState.subtitleSettings
                              .toSubtitleViewConfiguration(
                            isVod: isVod,
                            osdVisible: _osdVisible.value && !_isLocked,
                            osdBottomClearance:
                                SubtitleSettings.mobileOsdBottomClearance,
                          ),
                        )
                      : const ColoredBox(color: Colors.black),
                ),
                builder: (context, offset, videoChild) {
                  if (offset <= 0.0 ||
                      MediaQuery.disableAnimationsOf(context)) {
                    return videoChild!;
                  }
                  final progress = (offset / 120.0).clamp(0.0, 1.0);
                  return Transform.translate(
                    offset: Offset(0, offset * 0.55),
                    child: Transform.scale(
                      scale: 1.0 - progress * 0.08,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(progress * 16),
                        child: videoChild!,
                      ),
                    ),
                  );
                },
              ),

              // Live swipe-down dismiss feedback pill (isolated via ValueNotifier)
              ValueListenableBuilder<double>(
                valueListenable: _dismissDragOffset,
                builder: (context, offset, _) {
                  if (offset <= 12.0) return const SizedBox.shrink();
                  final progress =
                      (offset / _dismissDistanceThreshold).clamp(0.0, 1.0);
                  final ready = offset >= _dismissDistanceThreshold;
                  return IgnorePointer(
                    child: SafeArea(
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Opacity(
                            opacity: progress,
                            child: Container(
                              key: const Key(
                                'mobile_fullscreen_swipe_down_hint',
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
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
                                    Icons.keyboard_arrow_down_rounded,
                                    size: 16,
                                    color: ready
                                        ? MobileColors.accent
                                        : MobileColors.ink,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    ready
                                        ? 'Soltar para salir'
                                        : 'Desliza para salir',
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
                    ),
                  );
                },
              ),

              // Buffering indicator (isolated via ref.select)
              const _MobileBufferingIndicator(),

              // Skip Intro / Next Episode overlay for Series (isolated via ValueNotifier + ref.select)
              if (!_isLocked)
                ValueListenableBuilder<bool>(
                  valueListenable: _osdVisible,
                  builder: (_, osdVisible, _) => _MobileVodSegmentLayer(
                    osdVisible: osdVisible,
                    onSkipIntro: ctrl.skipIntro,
                    onNextEpisode: ctrl.playNextEpisode,
                  ),
                ),

              // Touch controls overlay (isolated via ValueListenableBuilder)
              ValueListenableBuilder<bool>(
                valueListenable: _osdVisible,
                builder: (context, osdVisible, _) => RepaintBoundary(
                  child: AnimatedOpacity(
                    opacity: osdVisible ? 1.0 : 0.0,
                    duration: AppMotion.duration(
                      context,
                      const Duration(milliseconds: 180),
                    ),
                    child: IgnorePointer(
                      ignoring: !osdVisible,
                      child: _isLocked
                          ? _buildLockedOverlay()
                          : _buildControlsOverlay(
                              context: context,
                              ctrl: ctrl,
                              isVod: isVod,
                              isPlaying: playerState.isPlaying,
                              isMuted: playerState.isMuted,
                              title: title,
                              subtitle: subtitle,
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLockedOverlay() {
    return SafeArea(
      child: Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(left: 20),
          child: FilledButton.icon(
            onPressed: () {
              setState(() => _isLocked = false);
              _syncSubtitlePadding();
              _kickOsdTimer(force: true);
            },
            style: FilledButton.styleFrom(
              backgroundColor: Colors.black87,
              foregroundColor: MobileColors.ink,
            ),
            icon: const Icon(Icons.lock_open_rounded, size: 18),
            label: const Text('Desbloquear'),
          ),
        ),
      ),
    );
  }

  Widget _buildControlsOverlay({
    required BuildContext context,
    required KromaController ctrl,
    required bool isVod,
    required bool isPlaying,
    required bool isMuted,
    required String title,
    required String? subtitle,
  }) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xB8000000),
            Color(0x18000000),
            Color(0x18000000),
            Color(0xCC000000),
          ],
          stops: [0.0, 0.28, 0.68, 1.0],
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            children: [
              // Top bar
              Row(
                children: [
                  IconButton(
                    onPressed: _exitPlayer,
                    tooltip: 'Volver',
                    icon: const Icon(
                      Icons.arrow_back_rounded,
                      color: MobileColors.ink,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: MobileColors.ink,
                          ),
                        ),
                        if (subtitle != null && subtitle.isNotEmpty)
                          Text(
                            subtitle,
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
                  const _MobileResolutionPill(),
                  Consumer(
                    builder: (_, ref, _) {
                      final castConnected = ref.watch(
                        castControllerProvider.select((s) => s.isConnected),
                      );
                      return IconButton(
                        onPressed: () {
                          _kickOsdTimer(force: true);
                          final s = ref.read(kromaControllerProvider);
                          final media = isVod && s.playingVod != null
                              ? CastController.fromVod(
                                  s.playingVod!,
                                  position: s.playbackPosition,
                                )
                              : (s.playingChannel != null
                                  ? CastController.fromChannel(
                                      s.playingChannel!,
                                      program: AppDatabase.lookupLiveProgram(
                                        s.playingChannel!,
                                        s.nowPlayingEpg,
                                      ),
                                    )
                                  : null);
                          MobileCastSheet.show(context, currentMedia: media);
                        },
                        tooltip: 'Enviar por Google Cast',
                        icon: Icon(
                          castConnected
                              ? Icons.cast_connected_rounded
                              : Icons.cast_rounded,
                          color: castConnected
                              ? MobileColors.accent
                              : MobileColors.ink,
                        ),
                      );
                    },
                  ),
                  IconButton(
                    onPressed: () {
                      _kickOsdTimer(force: true);
                      showDialog<void>(
                        context: context,
                        builder: (_) => const AudioSubtitleDialog(),
                      );
                    },
                    tooltip: 'Audio y subtítulos',
                    icon: const Icon(
                      Icons.subtitles_outlined,
                      color: MobileColors.ink,
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      setState(() => _isLocked = true);
                      _syncSubtitlePadding();
                      _kickOsdTimer(force: true);
                    },
                    tooltip: 'Bloquear pantalla',
                    icon: const Icon(
                      Icons.lock_outline_rounded,
                      color: MobileColors.ink,
                    ),
                  ),
                ],
              ),

              const Spacer(),

              // Center playback controls
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (isVod)
                    _CenterCircleBtn(
                      icon: Icons.replay_10_rounded,
                      onTap: () {
                        ctrl.seekRelative(const Duration(seconds: -10));
                        _kickOsdTimer(force: true);
                      },
                    )
                  else
                    _CenterCircleBtn(
                      icon: Icons.skip_previous_rounded,
                      onTap: () {
                        ctrl.zapRelative(-1);
                        _kickOsdTimer(force: true);
                      },
                    ),
                  const SizedBox(width: 28),
                  _CenterCircleBtn(
                    icon: isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    large: true,
                    onTap: () {
                      ctrl.togglePlayPause();
                      _kickOsdTimer(force: true);
                    },
                  ),
                  const SizedBox(width: 28),
                  if (isVod)
                    _CenterCircleBtn(
                      icon: Icons.forward_10_rounded,
                      onTap: () {
                        ctrl.seekRelative(const Duration(seconds: 10));
                        _kickOsdTimer(force: true);
                      },
                    )
                  else
                    _CenterCircleBtn(
                      icon: Icons.skip_next_rounded,
                      onTap: () {
                        ctrl.zapRelative(1);
                        _kickOsdTimer(force: true);
                      },
                    ),
                ],
              ),

              const Spacer(),

              // Bottom bar (VOD scrub bar OR Live TV status bar)
              if (isVod)
                _MobileVodScrubBar(
                  onUserInteraction: () => _kickOsdTimer(force: true),
                  onScrubStart: _onScrubStart,
                  onScrubEnd: _onScrubEnd,
                  onSeekCommit: (sec) {
                    ctrl.seekTo(Duration(seconds: sec.round()));
                    _kickOsdTimer(force: true);
                  },
                )
              else
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: MobileColors.liveRed,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'En directo',
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: MobileColors.ink,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () {
                        ctrl.toggleMute();
                        _kickOsdTimer(force: true);
                      },
                      icon: Icon(
                        isMuted
                            ? Icons.volume_off_rounded
                            : Icons.volume_up_rounded,
                        color: MobileColors.ink,
                      ),
                    ),
                    IconButton(
                      onPressed: _exitPlayer,
                      tooltip: 'Salir de pantalla completa',
                      icon: const Icon(
                        Icons.fullscreen_exit_rounded,
                        color: MobileColors.ink,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileBufferingIndicator extends ConsumerWidget {
  const _MobileBufferingIndicator();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isBuffering = ref.watch(
      kromaControllerProvider.select((s) => s.isBuffering),
    );
    if (!isBuffering) return const SizedBox.shrink();
    return const Center(
      child: CircularProgressIndicator(
        strokeWidth: 2.5,
        color: MobileColors.ink,
      ),
    );
  }
}

class _MobileResolutionPill extends ConsumerWidget {
  const _MobileResolutionPill();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final badge = ref.watch(
      kromaControllerProvider.select((s) => s.streamMetrics.resolutionBadge),
    );
    if (badge.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(
        horizontal: 7,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: MobileColors.hairlineStrong),
      ),
      child: Text(
        badge,
        style: const TextStyle(
          fontFamily: AppFonts.sans,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: MobileColors.ink,
        ),
      ),
    );
  }
}

class _MobileVodSegmentLayer extends ConsumerWidget {
  final bool osdVisible;
  final VoidCallback onSkipIntro;
  final VoidCallback onNextEpisode;

  const _MobileVodSegmentLayer({
    required this.osdVisible,
    required this.onSkipIntro,
    required this.onNextEpisode,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seg = ref.watch(
      kromaControllerProvider.select((s) {
        final vod = s.playingVod;
        if (vod == null || vod.contentType != MediaContentType.series) {
          return (
            showSkipIntro: false,
            showNextEpisode: false,
            nextCode: null as String?,
            nextTitle: null as String?,
          );
        }
        final segments = s.activeEpisodeSegments;
        final nextEp = s.nextEpisode;
        final showSkip = !s.vodPlaybackCompleted &&
            (segments?.shouldShowSkipIntro(s.playbackPosition) ?? false);
        final showNext = nextEp != null &&
            (segments?.shouldShowNextEpisode(
                  s.playbackPosition,
                  duration: s.playbackDuration,
                  hasNextEpisode: true,
                  playbackCompleted: s.vodPlaybackCompleted,
                ) ??
                (s.vodPlaybackCompleted ||
                    (s.playbackDuration >= const Duration(minutes: 5) &&
                        s.playbackPosition > Duration.zero &&
                        (s.playbackDuration - s.playbackPosition) <=
                            const Duration(seconds: 45))));
        return (
          showSkipIntro: showSkip,
          showNextEpisode: showNext,
          nextCode: nextEp?.episodeCode,
          nextTitle: nextEp?.title,
        );
      }),
    );

    return VodSegmentActionOverlay(
      showSkipIntro: seg.showSkipIntro,
      showNextEpisode: seg.showNextEpisode,
      nextEpisodeCode: seg.nextCode,
      nextEpisodeTitle: seg.nextTitle,
      osdVisible: osdVisible,
      onSkipIntro: onSkipIntro,
      onNextEpisode: onNextEpisode,
    );
  }
}

class _MobileVodScrubBar extends ConsumerStatefulWidget {
  final VoidCallback onUserInteraction;
  final VoidCallback onScrubStart;
  final VoidCallback onScrubEnd;
  final ValueChanged<double> onSeekCommit;

  const _MobileVodScrubBar({
    required this.onUserInteraction,
    required this.onScrubStart,
    required this.onScrubEnd,
    required this.onSeekCommit,
  });

  @override
  ConsumerState<_MobileVodScrubBar> createState() => _MobileVodScrubBarState();
}

class _MobileVodScrubBarState extends ConsumerState<_MobileVodScrubBar> {
  double? _scrubValueSec;

  @override
  Widget build(BuildContext context) {
    final timing = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          position: s.playbackPosition,
          duration: s.playbackDuration,
        ),
      ),
    );
    final totalSec = timing.duration.inSeconds.toDouble();
    if (totalSec <= 0) return const SizedBox.shrink();
    final currentSec =
        (_scrubValueSec ?? timing.position.inSeconds.toDouble())
            .clamp(0.0, totalSec);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: MobileColors.accent,
            inactiveTrackColor: Colors.white24,
            thumbColor: MobileColors.ink,
            trackHeight: 3.5,
            thumbShape: const RoundSliderThumbShape(
              enabledThumbRadius: 7,
            ),
          ),
          child: Slider(
            value: currentSec,
            min: 0,
            max: totalSec,
            onChangeStart: (_) => widget.onScrubStart(),
            onChanged: (v) {
              setState(() => _scrubValueSec = v);
              widget.onUserInteraction();
            },
            onChangeEnd: (v) {
              setState(() => _scrubValueSec = null);
              widget.onScrubEnd();
              widget.onSeekCommit(v);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Text(
                _fmt(Duration(seconds: currentSec.round())),
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 12,
                  fontFeatures: [FontFeature.tabularFigures()],
                  color: MobileColors.ink,
                ),
              ),
              const Spacer(),
              Text(
                _fmt(timing.duration),
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 12,
                  color: MobileColors.inkSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}

class _CenterCircleBtn extends StatelessWidget {
  final IconData icon;
  final bool large;
  final VoidCallback onTap;

  const _CenterCircleBtn({
    required this.icon,
    this.large = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final size = large ? 62.0 : 48.0;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Colors.black54,
          shape: BoxShape.circle,
          border: Border.all(color: MobileColors.hairlineStrong),
        ),
        child: Icon(
          icon,
          color: MobileColors.ink,
          size: large ? 36 : 26,
        ),
      ),
    );
  }
}
