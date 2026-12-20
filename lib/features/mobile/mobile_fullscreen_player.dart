import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/platform_capabilities.dart';
import '../../data/db/app_database.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/cast_service.dart';
import '../../player/iptv_player_controller.dart';
import '../player_screen/widgets/audio_subtitle_dialog.dart';
import '../player_screen/widgets/vod_segment_overlay.dart';
import 'mobile_cast_sheet.dart';
import 'mobile_theme.dart';

/// Dedicated landscape fullscreen video player for both Live TV and VOD
/// (Movies & Series). Automatically rotates to landscape on entry and
/// restores portrait orientation cleanly on exit.
class MobileFullscreenPlayerScreen extends ConsumerStatefulWidget {
  final bool stopVodOnExit;

  const MobileFullscreenPlayerScreen({
    super.key,
    this.stopVodOnExit = true,
  });

  static Future<void> open(
    BuildContext context, {
    bool stopVodOnExit = true,
  }) async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => MobileFullscreenPlayerScreen(
          stopVodOnExit: stopVodOnExit,
        ),
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 160),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  @override
  ConsumerState<MobileFullscreenPlayerScreen> createState() =>
      _MobileFullscreenPlayerScreenState();
}

class _MobileFullscreenPlayerScreenState
    extends ConsumerState<MobileFullscreenPlayerScreen> {
  bool _osdVisible = true;
  bool _isLocked = false;
  Timer? _osdTimer;
  double? _scrubValueSec;

  @override
  void initState() {
    super.initState();
    unawaited(PlatformCapabilities.enterMobileLandscapeFullscreen());
    _kickOsdTimer();
  }

  @override
  void dispose() {
    _osdTimer?.cancel();
    unawaited(PlatformCapabilities.enterMobilePortraitMode());
    super.dispose();
  }

  void _kickOsdTimer() {
    _osdTimer?.cancel();
    if (!_osdVisible && mounted) {
      setState(() => _osdVisible = true);
    }
    _osdTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _osdVisible = false);
    });
  }

  void _toggleOsd() {
    if (_osdVisible) {
      _osdTimer?.cancel();
      setState(() => _osdVisible = false);
    } else {
      _kickOsdTimer();
    }
  }

  Future<void> _exitPlayer() async {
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
    final state = ref.watch(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final isVod = state.playingVod != null;
    final channel = state.playingChannel;
    final vod = state.playingVod;

    final liveProg = channel != null
        ? AppDatabase.lookupLiveProgram(channel, state.nowPlayingEpg)
        : null;

    final title = isVod
        ? (vod!.contentType == MediaContentType.series
            ? '${vod.seriesName ?? vod.cleanTitle} · ${vod.episodeCode}'
            : vod.cleanTitle)
        : (channel?.name ?? 'KromaTV');

    final subtitle = isVod
        ? (vod!.contentType == MediaContentType.series ? vod.cleanTitle : null)
        : liveProg?.title;

    final segments = state.activeEpisodeSegments;
    final showSkipIntro = isVod &&
        vod!.contentType == MediaContentType.series &&
        !state.vodPlaybackCompleted &&
        (segments?.shouldShowSkipIntro(state.playbackPosition) ?? false);
    final showNextEpisode = isVod &&
        vod!.contentType == MediaContentType.series &&
        state.nextEpisode != null &&
        (segments?.shouldShowNextEpisode(
              state.playbackPosition,
              duration: state.playbackDuration,
              hasNextEpisode: true,
              playbackCompleted: state.vodPlaybackCompleted,
            ) ??
            (state.vodPlaybackCompleted ||
                (state.playbackDuration >= const Duration(minutes: 5) &&
                    state.playbackPosition > Duration.zero &&
                    (state.playbackDuration - state.playbackPosition) <=
                        const Duration(seconds: 45))));

    final totalSec = state.playbackDuration.inSeconds.toDouble();
    final currentSec =
        (_scrubValueSec ?? state.playbackPosition.inSeconds.toDouble())
            .clamp(0.0, totalSec > 0 ? totalSec : 1.0);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isLocked) {
          _kickOsdTimer();
          return;
        }
        _exitPlayer();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          onTap: _toggleOsd,
          behavior: HitTestBehavior.opaque,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Native libmpv video surface
              Video(
                controller: ctrl.videoController,
                controls: NoVideoControls,
                fill: Colors.black,
              ),

              // Buffering indicator
              if (state.isBuffering)
                const Center(
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: MobileColors.ink,
                  ),
                ),

              // Skip Intro / Next Episode overlay for Series
              if (!_isLocked)
                VodSegmentActionOverlay(
                  showSkipIntro: showSkipIntro,
                  showNextEpisode: showNextEpisode,
                  nextEpisodeCode: state.nextEpisode?.episodeCode,
                  nextEpisodeTitle: state.nextEpisode?.title,
                  osdVisible: _osdVisible,
                  onSkipIntro: ctrl.skipIntro,
                  onNextEpisode: ctrl.playNextEpisode,
                ),

              // Touch controls overlay
              AnimatedOpacity(
                opacity: _osdVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                child: IgnorePointer(
                  ignoring: !_osdVisible,
                  child: _isLocked
                      ? _buildLockedOverlay()
                      : _buildControlsOverlay(
                          context: context,
                          state: state,
                          ctrl: ctrl,
                          isVod: isVod,
                          title: title,
                          subtitle: subtitle,
                          totalSec: totalSec,
                          currentSec: currentSec,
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
              _kickOsdTimer();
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
    required KromaAppState state,
    required KromaController ctrl,
    required bool isVod,
    required String title,
    required String? subtitle,
    required double totalSec,
    required double currentSec,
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
                  if (state.streamMetrics.resolutionBadge.isNotEmpty)
                    Container(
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
                        state.streamMetrics.resolutionBadge,
                        style: const TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: MobileColors.ink,
                        ),
                      ),
                    ),
                  Consumer(
                    builder: (_, ref, _) {
                      final castConnected = ref.watch(
                        castControllerProvider.select((s) => s.isConnected),
                      );
                      return IconButton(
                        onPressed: () {
                          _kickOsdTimer();
                          final media = isVod && state.playingVod != null
                              ? CastController.fromVod(
                                  state.playingVod!,
                                  position: state.playbackPosition,
                                )
                              : (state.playingChannel != null
                                  ? CastController.fromChannel(
                                      state.playingChannel!,
                                      program: AppDatabase.lookupLiveProgram(
                                        state.playingChannel!,
                                        state.nowPlayingEpg,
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
                      _kickOsdTimer();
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
                      _kickOsdTimer();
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
                        _kickOsdTimer();
                      },
                    )
                  else
                    _CenterCircleBtn(
                      icon: Icons.skip_previous_rounded,
                      onTap: () {
                        ctrl.zapRelative(-1);
                        _kickOsdTimer();
                      },
                    ),
                  const SizedBox(width: 28),
                  _CenterCircleBtn(
                    icon: state.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    large: true,
                    onTap: () {
                      ctrl.togglePlayPause();
                      _kickOsdTimer();
                    },
                  ),
                  const SizedBox(width: 28),
                  if (isVod)
                    _CenterCircleBtn(
                      icon: Icons.forward_10_rounded,
                      onTap: () {
                        ctrl.seekRelative(const Duration(seconds: 10));
                        _kickOsdTimer();
                      },
                    )
                  else
                    _CenterCircleBtn(
                      icon: Icons.skip_next_rounded,
                      onTap: () {
                        ctrl.zapRelative(1);
                        _kickOsdTimer();
                      },
                    ),
                ],
              ),

              const Spacer(),

              // Bottom bar (VOD scrub bar OR Live TV status bar)
              if (isVod && totalSec > 0)
                Column(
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
                        onChanged: (v) {
                          setState(() => _scrubValueSec = v);
                          _kickOsdTimer();
                        },
                        onChangeEnd: (v) {
                          setState(() => _scrubValueSec = null);
                          ctrl.seekTo(Duration(seconds: v.round()));
                          _kickOsdTimer();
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
                              color: MobileColors.ink,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            _fmt(state.playbackDuration),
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
                        _kickOsdTimer();
                      },
                      icon: Icon(
                        state.isMuted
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
