import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/platform_capabilities.dart';
import '../../../data/db/app_database.dart';
import '../../../data/models/vod_item.dart';
import '../../../player/iptv_player_controller.dart';
import '../../vod/widgets/vod_poster_card.dart';

/// Unified bottom HUD for both Live TV and VOD (Movies / Series).
class OsdChannelBanner extends ConsumerWidget {
  final bool visible;
  final bool isOsFullscreen;
  final VoidCallback onToggleOsFullscreen;
  final FocusNode? osdBarFocusNode;
  final FocusNode? playButtonFocusNode;
  final FocusOnKeyEventCallback? onOsdKeyEvent;

  const OsdChannelBanner({
    super.key,
    required this.visible,
    required this.isOsFullscreen,
    required this.onToggleOsFullscreen,
    this.osdBarFocusNode,
    this.playButtonFocusNode,
    this.onOsdKeyEvent,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);

    if (!state.hasActivePlayback) return const SizedBox.shrink();

    final isVod = state.playingVod != null;
    final vod = state.playingVod;
    final channel = state.playingChannel;
    final liveProg = channel != null
        ? AppDatabase.lookupLiveProgram(channel, state.nowPlayingEpg)
        : null;
    final now = DateTime.now();
    final metrics = state.streamMetrics;

    final posSec = state.playbackPosition.inSeconds.toDouble();
    final durSec = state.playbackDuration.inSeconds.toDouble();

    final audioTracks = state.availableTracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    final subTracks = state.availableTracks.subtitle
        .where((t) => t.id != 'auto')
        .toList();

    return ExcludeFocus(
      excluding: !visible,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
        opacity: visible ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 200),
        child: Container(
          padding: const EdgeInsets.fromLTRB(26, 26, 26, 20),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                AppColors.bgVoid.withValues(alpha: 0.86),
                AppColors.bgVoid.withValues(alpha: 0.97),
              ],
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isVod && durSec > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Text(
                        _fmtDuration(state.playbackPosition),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ExcludeFocus(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 4,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 7,
                              ),
                            ),
                            child: Slider(
                              value: posSec.clamp(0.0, durSec),
                              min: 0.0,
                              max: durSec,
                              activeColor: AppColors.accentCyan,
                              inactiveColor: AppColors.borderStrong,
                              onChanged: (v) =>
                                  ctrl.seekTo(Duration(seconds: v.round())),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        _fmtDuration(state.playbackDuration),
                        style: const TextStyle(
                          fontSize: 12,
                          fontFeatures: [FontFeature.tabularFigures()],
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: isVod ? 42 : 58,
                    height: isVod ? 58 : 44,
                    padding: EdgeInsets.all(isVod ? 0 : 5),
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: AppColors.bgElevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: _thumb(isVod ? vod?.posterUrl : channel?.logoUrl, isVod),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (isVod &&
                                vod!.contentType == MediaContentType.series) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2.5,
                                ),
                                margin: const EdgeInsets.only(right: 8),
                                decoration: BoxDecoration(
                                  color: AppColors.accentBluePill,
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  vod.episodeCode,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.accentCyan,
                                  ),
                                ),
                              ),
                            ],
                            Flexible(
                              child: Text(
                                isVod
                                    ? (vod!.seriesName ?? vod.cleanTitle)
                                    : channel!.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 18.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            if (isVod && vod!.rating != null) ...[
                              const SizedBox(width: 10),
                              RatingBadge(rating: vod.rating),
                            ],
                            if (metrics.resolutionBadge.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.accentBluePill,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: AppColors.accentCyan
                                        .withValues(alpha: 0.5),
                                  ),
                                ),
                                child: Text(
                                  [
                                    metrics.resolutionBadge,
                                    if (metrics.fpsBadge.isNotEmpty)
                                      metrics.fpsBadge,
                                    if (metrics.isHdr) 'HDR',
                                  ].join(' · '),
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.accentCyan,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 5),
                        if (isVod)
                          Text(
                            [
                              if (vod!.contentType == MediaContentType.series)
                                vod.title,
                              if (vod.year != null) '${vod.year}',
                              if (vod.genres != null && vod.genres!.isNotEmpty)
                                vod.genres!,
                              if (vod.genres == null) vod.groupName,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          )
                        else if (liveProg != null) ...[
                          Row(
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                margin: const EdgeInsets.only(right: 6),
                                decoration: const BoxDecoration(
                                  color: AppColors.accentLive,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  '${liveProg.title}  ·  ${liveProg.timeRangeLabel}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          SizedBox(
                            width: 340,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(
                                value: liveProg.progressAt(now),
                                minHeight: 3.5,
                                backgroundColor: AppColors.borderSubtle,
                                valueColor: const AlwaysStoppedAnimation<Color>(
                                  AppColors.accentCyan,
                                ),
                              ),
                            ),
                          ),
                        ] else
                          Text(
                            channel!.groupName,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Focus(
                    focusNode: osdBarFocusNode,
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: onOsdKeyEvent,
                    child: FocusTraversalGroup(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isVod) ...[
                            IconButton(
                              tooltip: 'Retroceder 10s (←)',
                              icon: const Icon(Icons.replay_10_rounded),
                              onPressed: () => ctrl.seekRelative(
                                const Duration(seconds: -10),
                              ),
                            ),
                            IconButton(
                              focusNode: playButtonFocusNode,
                              tooltip: state.isPlaying
                                  ? 'Pausar (Espacio)'
                                  : 'Reanudar (Espacio)',
                              icon: Icon(
                                state.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 28,
                              ),
                              onPressed: ctrl.togglePlayPause,
                            ),
                            IconButton(
                              tooltip: 'Adelantar 10s (→)',
                              icon: const Icon(Icons.forward_10_rounded),
                              onPressed: () => ctrl.seekRelative(
                                const Duration(seconds: 10),
                              ),
                            ),
                            if (state.nextEpisode != null)
                              TextButton.icon(
                                onPressed: ctrl.playNextEpisode,
                                icon: const Icon(
                                  Icons.skip_next_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  'Sig. (${state.nextEpisode!.episodeCode})',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                          ] else ...[
                            IconButton(
                              tooltip: 'Canal anterior (↑)',
                              icon: const Icon(Icons.skip_previous_rounded),
                              onPressed: () => ctrl.zapRelative(-1),
                            ),
                            IconButton(
                              focusNode: playButtonFocusNode,
                              tooltip: state.isPlaying
                                  ? 'Pausar (Espacio)'
                                  : 'Reanudar (Espacio)',
                              icon: Icon(
                                state.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                              ),
                              onPressed: ctrl.togglePlayPause,
                            ),
                            IconButton(
                              tooltip: 'Canal siguiente (↓)',
                              icon: const Icon(Icons.skip_next_rounded),
                              onPressed: () => ctrl.zapRelative(1),
                            ),
                          ],
                          if (audioTracks.length > 1)
                            _OsdPopupFocusRing(
                              child: PopupMenuButton<AudioTrack>(
                                tooltip: 'Pista de audio',
                                icon: const Icon(
                                  Icons.audiotrack_rounded,
                                  size: 20,
                                ),
                                color: AppColors.bgElevated,
                                onSelected: ctrl.setAudioTrack,
                                itemBuilder: (_) => audioTracks
                                    .map(
                                      (t) => PopupMenuItem(
                                        value: t,
                                        child: Text(
                                          t.title ??
                                              t.language ??
                                              'Pista ${t.id}',
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                            ),
                          if (subTracks.isNotEmpty)
                            _OsdPopupFocusRing(
                              child: PopupMenuButton<SubtitleTrack>(
                                tooltip: 'Subtítulos',
                                icon: const Icon(
                                  Icons.subtitles_outlined,
                                  size: 20,
                                ),
                                color: AppColors.bgElevated,
                                onSelected: ctrl.setSubtitleTrack,
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: SubtitleTrack.no(),
                                    child: const Text('Desactivados'),
                                  ),
                                  ...subTracks
                                      .where((t) => t.id != 'no')
                                      .map(
                                        (t) => PopupMenuItem(
                                          value: t,
                                          child: Text(
                                            t.title ??
                                                t.language ??
                                                'Subtítulo ${t.id}',
                                          ),
                                        ),
                                      ),
                                ],
                              ),
                            ),
                          if (PlatformCapabilities.isDesktop) ...[
                            const SizedBox(width: 4),
                            IconButton(
                              tooltip: state.isMuted
                                  ? 'Activar sonido (M)'
                                  : 'Silenciar (M)',
                              icon: Icon(
                                state.isMuted
                                    ? Icons.volume_off_rounded
                                    : Icons.volume_up_rounded,
                              ),
                              onPressed: ctrl.toggleMute,
                            ),
                            SizedBox(
                              width: 76,
                              child: ExcludeFocus(
                                child: SliderTheme(
                                  data: SliderTheme.of(context).copyWith(
                                    trackHeight: 2.5,
                                    thumbShape: const RoundSliderThumbShape(
                                      enabledThumbRadius: 5.5,
                                    ),
                                    overlayShape:
                                        const RoundSliderOverlayShape(
                                      overlayRadius: 11,
                                    ),
                                  ),
                                  child: Slider(
                                    value: state.isMuted ? 0 : state.volume,
                                    min: 0,
                                    max: 100,
                                    activeColor: AppColors.accentCyan,
                                    inactiveColor: AppColors.borderSubtle,
                                    onChanged: (v) => ctrl.adjustVolume(
                                      v - (state.isMuted ? 0 : state.volume),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: () => ctrl.toggleGuide(true),
                            style: ButtonStyle(
                              foregroundColor: WidgetStateProperty.all(
                                AppColors.textPrimary,
                              ),
                              backgroundColor: WidgetStateProperty.resolveWith(
                                (states) => states.contains(WidgetState.focused)
                                    ? AppColors.accentCyan
                                        .withValues(alpha: 0.2)
                                    : AppColors.bgElevated
                                        .withValues(alpha: 0.85),
                              ),
                              side: WidgetStateProperty.resolveWith(
                                (states) => BorderSide(
                                  color: states.contains(WidgetState.focused)
                                      ? AppColors.accentCyan
                                      : AppColors.borderStrong,
                                  width: states.contains(WidgetState.focused)
                                      ? 1.8
                                      : 1.0,
                                ),
                              ),
                              padding: WidgetStateProperty.all(
                                const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 10,
                                ),
                              ),
                            ),
                            icon: Icon(
                              isVod
                                  ? Icons.grid_view_rounded
                                  : Icons.view_quilt_rounded,
                              size: 16,
                            ),
                            label: Text(
                              isVod ? 'Catálogo' : 'Guía',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (PlatformCapabilities.isDesktop) ...[
                            const SizedBox(width: 8),
                            FilledButton.icon(
                              onPressed: onToggleOsFullscreen,
                              style: ButtonStyle(
                                backgroundColor: WidgetStateProperty.all(
                                  isOsFullscreen
                                      ? AppColors.accentCyan
                                      : AppColors.accentBluePill,
                                ),
                                foregroundColor: WidgetStateProperty.all(
                                  isOsFullscreen
                                      ? AppColors.bgVoid
                                      : AppColors.accentCyan,
                                ),
                                side: WidgetStateProperty.resolveWith(
                                  (states) => BorderSide(
                                    color: states.contains(WidgetState.focused)
                                        ? Colors.white
                                        : AppColors.accentCyan
                                            .withValues(alpha: 0.65),
                                    width: states.contains(WidgetState.focused)
                                        ? 1.8
                                        : 1.0,
                                  ),
                                ),
                                padding: WidgetStateProperty.all(
                                  const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 10,
                                  ),
                                ),
                              ),
                              icon: Icon(
                                isOsFullscreen
                                    ? Icons.fullscreen_exit_rounded
                                    : Icons.fullscreen_rounded,
                                size: 18,
                              ),
                              label: Text(
                                isOsFullscreen
                                    ? 'Salir monitor (F11)'
                                    : 'Pantalla completa (F11)',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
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
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _thumb(String? url, bool isVod) {
    if (url != null && url.startsWith('http')) {
      return CachedNetworkImage(
        imageUrl: url,
        fit: isVod ? BoxFit.cover : BoxFit.contain,
        errorWidget: (_, _, _) => Icon(
          isVod ? Icons.movie_rounded : Icons.tv_rounded,
          color: AppColors.textMuted,
        ),
      );
    }
    return Icon(
      isVod ? Icons.movie_rounded : Icons.tv_rounded,
      color: AppColors.textMuted,
    );
  }

  String _fmtDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}

class _OsdPopupFocusRing extends StatefulWidget {
  final Widget child;
  const _OsdPopupFocusRing({required this.child});

  @override
  State<_OsdPopupFocusRing> createState() => _OsdPopupFocusRingState();
}

class _OsdPopupFocusRingState extends State<_OsdPopupFocusRing> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      onFocusChange: (f) {
        if (_focused != f) setState(() => _focused = f);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _focused
              ? AppColors.accentCyan.withValues(alpha: 0.18)
              : Colors.transparent,
          border: Border.all(
            color: _focused ? AppColors.accentCyan : Colors.transparent,
            width: 1.6,
          ),
        ),
        child: widget.child,
      ),
    );
  }
}
