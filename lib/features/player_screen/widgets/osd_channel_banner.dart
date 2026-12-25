import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/channel_name_normalizer.dart';
import '../../../core/utils/platform_capabilities.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/db/app_database.dart';
import '../../../data/models/channel.dart';
import '../../../data/models/vod_item.dart';
import '../../../player/iptv_player_controller.dart';
import '../../vod/widgets/vod_poster_card.dart';
import 'audio_subtitle_dialog.dart';
import 'stream_quality_diagnostics.dart';

/// Clean cinematic bottom HUD for both Live TV and VOD (zero metadata boxes).
class OsdChannelBanner extends ConsumerWidget {
  final bool visible;
  final bool isOsFullscreen;
  final VoidCallback onToggleOsFullscreen;
  final VoidCallback? onTitleTap;
  final FocusNode? osdBarFocusNode;
  final FocusNode? titleFocusNode;
  final FocusNode? firstControlFocusNode;
  final FocusNode? playButtonFocusNode;
  final FocusOnKeyEventCallback? onOsdKeyEvent;

  const OsdChannelBanner({
    super.key,
    required this.visible,
    required this.isOsFullscreen,
    required this.onToggleOsFullscreen,
    this.onTitleTap,
    this.osdBarFocusNode,
    this.titleFocusNode,
    this.firstControlFocusNode,
    this.playButtonFocusNode,
    this.onOsdKeyEvent,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final osd = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          hasActivePlayback: s.hasActivePlayback,
          playingVod: s.playingVod,
          playingChannel: s.playingChannel,
          playingChannelVariants: s.playingChannelVariants,
          liveProgram: s.playingChannel != null
              ? AppDatabase.lookupLiveProgram(
                  s.playingChannel!,
                  s.nowPlayingEpg,
                )
              : null,
          availableTracks: s.availableTracks,
          isPlaying: s.isPlaying,
          recentChannels: s.recentChannels,
          nextEpisode: s.nextEpisode,
        ),
      ),
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);

    if (!osd.hasActivePlayback) return const SizedBox.shrink();

    final isVod = osd.playingVod != null;
    final vod = osd.playingVod;
    final channel = osd.playingChannel;
    final liveProg = osd.liveProgram;
    final now = DateTime.now();

    final audioTracks = osd.availableTracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();

    return ExcludeFocus(
      excluding: !visible,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1.0 : 0.0,
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 190),
          ),
          child: RepaintBoundary(
            child: Container(
            padding: const EdgeInsets.fromLTRB(28, 34, 28, 22),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  AppColors.canvas.withValues(alpha: 0.84),
                  AppColors.canvas.withValues(alpha: 0.96),
                ],
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isVod) _OsdVodSeekBar(onSeek: ctrl.seekTo),
                Focus(
                  focusNode: osdBarFocusNode,
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: onOsdKeyEvent,
                  child: FocusTraversalGroup(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Tooltip(
                            message: isVod
                                ? (vod!.contentType == MediaContentType.series
                                    ? 'Ver información de la serie'
                                    : 'Ver información de la película')
                                : 'Ver guía de televisión de este canal',
                            child: TvFocusable(
                              focusNode: titleFocusNode,
                              onTap: onTitleTap,
                              ensureVisibleOnFocus: false,
                              builder: (context, highlighted, focused) =>
                                  AnimatedContainer(
                                duration: AppMotion.duration(
                                  context,
                                  const Duration(milliseconds: 110),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: focused
                                      ? AppColors.surfaceLift
                                      : (highlighted && onTitleTap != null
                                          ? AppColors.ink.withValues(alpha: 0.08)
                                          : Colors.transparent),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: focused
                                        ? AppColors.focusRing
                                        : Colors.transparent,
                                    width: 1.5,
                                  ),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    // Unboxed channel logo or clean borderless VOD poster
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(
                                        isVod ? 6 : 0,
                                      ),
                                      child: SizedBox(
                                        width: isVod ? 40 : 52,
                                        height: isVod ? 56 : 36,
                                        child: _thumb(
                                          isVod
                                              ? vod?.posterUrl
                                              : channel?.logoUrl,
                                          isVod,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.baseline,
                                            textBaseline:
                                                TextBaseline.alphabetic,
                                            children: [
                                              if (isVod &&
                                                  vod!.contentType ==
                                                      MediaContentType
                                                          .series) ...[
                                                Text(
                                                  vod.episodeCode,
                                                  style: const TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w700,
                                                    fontFeatures: [
                                                      FontFeature
                                                          .tabularFigures(),
                                                    ],
                                                    color:
                                                        AppColors.signalAmber,
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                              ],
                                              Flexible(
                                                child: Text(
                                                  isVod
                                                      ? (vod!.seriesName ??
                                                          vod.cleanTitle)
                                                      : channel!.name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 19,
                                                    fontWeight: FontWeight.w700,
                                                    letterSpacing: -0.25,
                                                    color: AppColors.ink,
                                                  ),
                                                ),
                                              ),
                                              if (onTitleTap != null) ...[
                                                const SizedBox(width: 6),
                                                Icon(
                                                  isVod
                                                      ? Icons
                                                          .info_outline_rounded
                                                      : Icons
                                                          .view_agenda_outlined,
                                                  size: 16,
                                                  color: (focused || highlighted)
                                                      ? AppColors.ink
                                                      : AppColors.inkMuted,
                                                ),
                                              ],
                                              if (isVod &&
                                                  vod!.rating != null) ...[
                                                const SizedBox(width: 12),
                                                RatingBadge(rating: vod.rating),
                                              ],
                                              const _OsdResolutionBadge(),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          if (isVod)
                                            Text(
                                              [
                                                if (vod!.contentType ==
                                                    MediaContentType.series)
                                                  vod.title,
                                                if (vod.year != null)
                                                  '${vod.year}',
                                                if (vod.genres != null &&
                                                    vod.genres!.isNotEmpty)
                                                  vod.genres!,
                                                if (vod.genres == null)
                                                  vod.groupName,
                                              ].join('   '),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 12.5,
                                                color: AppColors.inkSecondary,
                                              ),
                                            )
                                          else if (liveProg != null) ...[
                                            Row(
                                              children: [
                                                Container(
                                                  width: 6,
                                                  height: 6,
                                                  margin: const EdgeInsets.only(
                                                    right: 7,
                                                  ),
                                                  decoration:
                                                      const BoxDecoration(
                                                    color: AppColors.onAirRed,
                                                    shape: BoxShape.circle,
                                                  ),
                                                ),
                                                Flexible(
                                                  child: Text(
                                                    liveProg.title,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                      color: AppColors
                                                          .inkSecondary,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 12),
                                                Text(
                                                  liveProg.timeRangeLabel,
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontFeatures: [
                                                      FontFeature
                                                          .tabularFigures(),
                                                    ],
                                                    color: AppColors.inkMuted,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            SizedBox(
                                              width: 320,
                                              child: ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(2),
                                                child: LinearProgressIndicator(
                                                  value:
                                                      liveProg.progressAt(now),
                                                  minHeight: 2.5,
                                                  backgroundColor:
                                                      AppColors.hairline,
                                                  valueColor:
                                                      const AlwaysStoppedAnimation<
                                                          Color>(
                                                    AppColors.signalAmber,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ] else
                                            Text(
                                              channel!.groupName,
                                              style: const TextStyle(
                                                fontSize: 12.5,
                                                color: AppColors.inkMuted,
                                              ),
                                            ),
                                          const _OsdDiagnosticsLine(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isVod) ...[
                              IconButton(
                                focusNode: firstControlFocusNode,
                                tooltip: 'Retroceder 10s (←)',
                                icon: const Icon(Icons.replay_10_rounded),
                                color: AppColors.inkSecondary,
                                onPressed: () => ctrl.seekRelative(
                                  const Duration(seconds: -10),
                                ),
                              ),
                              IconButton(
                                focusNode: playButtonFocusNode,
                                tooltip: osd.isPlaying
                                    ? 'Pausar (Espacio)'
                                    : 'Reanudar (Espacio)',
                                icon: Icon(
                                  osd.isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 28,
                                ),
                                color: AppColors.ink,
                                onPressed: ctrl.togglePlayPause,
                              ),
                              IconButton(
                                tooltip: 'Adelantar 10s (→)',
                                icon: const Icon(Icons.forward_10_rounded),
                                color: AppColors.inkSecondary,
                                onPressed: () => ctrl.seekRelative(
                                  const Duration(seconds: 10),
                                ),
                              ),
                              if (osd.nextEpisode != null)
                                TextButton.icon(
                                  onPressed: ctrl.playNextEpisode,
                                  style: TextButton.styleFrom(
                                    foregroundColor: AppColors.ink,
                                  ),
                                  icon: const Icon(
                                    Icons.skip_next_rounded,
                                    size: 18,
                                  ),
                                  label: Text(
                                    'Siguiente (${osd.nextEpisode!.episodeCode})',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ] else ...[
                              IconButton(
                                focusNode: firstControlFocusNode,
                                tooltip: 'Canal anterior (↑)',
                                icon: const Icon(Icons.skip_previous_rounded),
                                color: AppColors.inkSecondary,
                                onPressed: () => ctrl.zapRelative(-1),
                              ),
                              IconButton(
                                focusNode: playButtonFocusNode,
                                tooltip: osd.isPlaying
                                    ? 'Pausar (Espacio)'
                                    : 'Reanudar (Espacio)',
                                icon: Icon(
                                  osd.isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 26,
                                ),
                                color: AppColors.ink,
                                onPressed: ctrl.togglePlayPause,
                              ),
                              IconButton(
                                tooltip: 'Canal siguiente (↓)',
                                icon: const Icon(Icons.skip_next_rounded),
                                color: AppColors.inkSecondary,
                                onPressed: () => ctrl.zapRelative(1),
                              ),
                              if (osd.recentChannels.isNotEmpty)
                                _OsdPopupFocusRing(
                                  borderRadius: 8,
                                  child: PopupMenuButton<Channel>(
                                    tooltip: 'Canales recientes',
                                    constraints: const BoxConstraints(
                                      minWidth: 260,
                                      maxWidth: 340,
                                      maxHeight: 380,
                                    ),
                                    onSelected: (ch) => ctrl.playChannel(
                                      ch,
                                      keepGuideOpen: false,
                                    ),
                                    itemBuilder: (_) {
                                      final latestNowEpg = ref
                                          .read(kromaControllerProvider)
                                          .nowPlayingEpg;
                                      return osd.recentChannels
                                        .take(10)
                                        .map((ch) {
                                      final isCur =
                                          osd.playingChannel?.id == ch.id;
                                      final prog = AppDatabase.lookupLiveProgram(
                                        ch,
                                        latestNowEpg,
                                      );
                                      return PopupMenuItem<Channel>(
                                        value: ch,
                                        height: 46,
                                        child: Row(
                                          children: [
                                            SizedBox(
                                              width: 28,
                                              height: 20,
                                              child: (ch.logoUrl != null &&
                                                      ch.logoUrl!
                                                          .startsWith('http'))
                                                  ? CachedNetworkImage(
                                                      imageUrl: ch.logoUrl!,
                                                      fit: BoxFit.contain,
                                                      memCacheWidth: 64,
                                                      memCacheHeight: 44,
                                                      maxWidthDiskCache: 96,
                                                      maxHeightDiskCache: 64,
                                                      fadeInDuration:
                                                          Duration.zero,
                                                      filterQuality:
                                                          FilterQuality.low,
                                                      errorWidget: (_, _, _) =>
                                                          const Icon(
                                                        Icons.tv_rounded,
                                                        size: 16,
                                                        color:
                                                            AppColors.inkMuted,
                                                      ),
                                                    )
                                                  : const Icon(
                                                      Icons.tv_rounded,
                                                      size: 16,
                                                      color: AppColors.inkMuted,
                                                    ),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    ch.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 12.8,
                                                      fontWeight: isCur
                                                          ? FontWeight.w600
                                                          : FontWeight.w500,
                                                      color: AppColors.ink,
                                                    ),
                                                  ),
                                                  if (prog != null)
                                                    Text(
                                                      prog.title,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 11,
                                                        color:
                                                            AppColors.inkMuted,
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                            if (isCur) ...[
                                              const SizedBox(width: 8),
                                              const Icon(
                                                Icons.graphic_eq_rounded,
                                                size: 14,
                                                color: AppColors.playingGreen,
                                              ),
                                            ],
                                          ],
                                        ),
                                      );
                                    }).toList();
                                    },
                                    child: const Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.history_rounded,
                                            size: 18,
                                            color: AppColors.inkSecondary,
                                          ),
                                          SizedBox(width: 6),
                                          Text(
                                            'Recientes',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w500,
                                              color: AppColors.inkSecondary,
                                            ),
                                          ),
                                          SizedBox(width: 2),
                                          Icon(
                                            Icons.keyboard_arrow_down_rounded,
                                            size: 15,
                                            color: AppColors.inkMuted,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              if (channel != null)
                                _buildChannelVariantsButton(
                                  currentChannel: channel,
                                  variants: osd.playingChannelVariants,
                                  onSelect: (ch) => ctrl.playChannel(
                                    ch,
                                    keepGuideOpen: false,
                                  ),
                                ),
                            ],
                            if (isVod)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: TvFocusable(
                                  ensureVisibleOnFocus: false,
                                  onTap: () =>
                                      AudioSubtitleDialog.show(context),
                                  builder: (context, highlighted, focused) =>
                                      AnimatedContainer(
                                    duration: AppMotion.duration(
                                      context,
                                      const Duration(milliseconds: 110),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 11,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: focused
                                          ? AppColors.surfaceLift
                                          : (highlighted
                                              ? AppColors.ink
                                                  .withValues(alpha: 0.08)
                                              : Colors.transparent),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: focused
                                            ? AppColors.focusRing
                                            : Colors.transparent,
                                        width: 1.5,
                                      ),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.subtitles_outlined,
                                          size: 18,
                                          color: AppColors.inkSecondary,
                                        ),
                                        SizedBox(width: 6),
                                        Text(
                                          'Audio y subtítulos',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w500,
                                            color: AppColors.inkSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              )
                            else if (audioTracks.length > 1)
                              _OsdPopupFocusRing(
                                child: PopupMenuButton<AudioTrack>(
                                  tooltip: 'Pista de audio',
                                  icon: const Icon(
                                    Icons.audiotrack_rounded,
                                    size: 19,
                                    color: AppColors.inkSecondary,
                                  ),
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
                            if (PlatformCapabilities.isDesktop)
                              const _OsdDesktopVolumeControls(),
                            if (PlatformCapabilities.isDesktop) ...[
                              const SizedBox(width: 6),
                              IconButton(
                                tooltip: isOsFullscreen
                                    ? 'Salir de pantalla completa (F11)'
                                    : 'Pantalla completa (F11)',
                                icon: Icon(
                                  isOsFullscreen
                                      ? Icons.fullscreen_exit_rounded
                                      : Icons.fullscreen_rounded,
                                  size: 22,
                                ),
                                color: AppColors.ink,
                                onPressed: onToggleOsFullscreen,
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
          ),
        ),
      ),
    );
  }

  Widget _buildChannelVariantsButton({
    required Channel currentChannel,
    required List<Channel> variants,
    required ValueChanged<Channel> onSelect,
  }) {
    final list = variants.isNotEmpty ? variants : [currentChannel];
    final count = list.length;
    return _OsdPopupFocusRing(
      borderRadius: 8,
      child: PopupMenuButton<Channel>(
        tooltip: 'Más versiones de este canal',
        constraints: const BoxConstraints(
          minWidth: 270,
          maxWidth: 360,
          maxHeight: 400,
        ),
        onSelected: (ch) {
          if (ch.id != currentChannel.id || ch.streamUrl != currentChannel.streamUrl) {
            onSelect(ch);
          }
        },
        itemBuilder: (_) {
          if (count <= 1) {
            return [
              PopupMenuItem<Channel>(
                enabled: false,
                height: 44,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      currentChannel.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.8,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                    const Text(
                      'No hay otras versiones de este canal en tu lista',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ];
          }
          return list.map((ch) {
            final isCur = (currentChannel.id != null &&
                    ch.id == currentChannel.id) ||
                ch.streamUrl == currentChannel.streamUrl;
            final badge = ChannelNameNormalizer.extractBadgeFromName(ch.name);
            return PopupMenuItem<Channel>(
              value: ch,
              height: 48,
              child: Row(
                children: [
                  if (badge != null)
                    Container(
                      width: 38,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: isCur
                            ? AppColors.signalAmber.withValues(alpha: 0.22)
                            : AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: isCur
                              ? AppColors.signalAmber.withValues(alpha: 0.6)
                              : AppColors.hairline,
                        ),
                      ),
                      child: Text(
                        badge,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: isCur
                              ? AppColors.signalAmber
                              : AppColors.inkSecondary,
                        ),
                      ),
                    )
                  else
                    const SizedBox(
                      width: 38,
                      child: Icon(
                        Icons.live_tv_rounded,
                        size: 16,
                        color: AppColors.inkMuted,
                      ),
                    ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ch.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.8,
                            fontWeight:
                                isCur ? FontWeight.w600 : FontWeight.w500,
                            color: AppColors.ink,
                          ),
                        ),
                        if (ch.groupName.isNotEmpty)
                          Text(
                            ch.groupName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.inkMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (isCur) ...[
                    const SizedBox(width: 8),
                    const Icon(
                      Icons.graphic_eq_rounded,
                      size: 14,
                      color: AppColors.playingGreen,
                    ),
                  ],
                ],
              ),
            );
          }).toList();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 8,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.layers_rounded,
                size: 18,
                color: AppColors.inkSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                count > 1 ? 'Versiones ($count)' : 'Versiones',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: AppColors.inkSecondary,
                ),
              ),
              const SizedBox(width: 2),
              const Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 15,
                color: AppColors.inkMuted,
              ),
            ],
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
        memCacheWidth: isVod ? 96 : 120,
        memCacheHeight: isVod ? 132 : 84,
        maxWidthDiskCache: isVod ? 128 : 144,
        maxHeightDiskCache: isVod ? 180 : 108,
        fadeInDuration: Duration.zero,
        filterQuality: FilterQuality.low,
        errorWidget: (_, _, _) => Icon(
          isVod ? Icons.movie_rounded : Icons.tv_rounded,
          color: AppColors.inkMuted,
        ),
      );
    }
    return Icon(
      isVod ? Icons.movie_rounded : Icons.tv_rounded,
      color: AppColors.inkMuted,
    );
  }
}

class _OsdDesktopVolumeControls extends ConsumerWidget {
  const _OsdDesktopVolumeControls();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audio = ref.watch(
      kromaControllerProvider.select(
        (s) => (isMuted: s.isMuted, volume: s.volume),
      ),
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(width: 4),
        IconButton(
          tooltip: audio.isMuted ? 'Activar sonido (M)' : 'Silenciar (M)',
          icon: Icon(
            audio.isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            size: 20,
          ),
          color: AppColors.inkSecondary,
          onPressed: ctrl.toggleMute,
        ),
        SizedBox(
          width: 76,
          child: ExcludeFocus(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.5,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 5,
                ),
                overlayShape: const RoundSliderOverlayShape(
                  overlayRadius: 10,
                ),
              ),
              child: Slider(
                value: audio.isMuted ? 0 : audio.volume,
                min: 0,
                max: 100,
                activeColor: AppColors.ink,
                inactiveColor: AppColors.hairlineStrong,
                onChanged: (v) => ctrl.adjustVolume(
                  v - (audio.isMuted ? 0 : audio.volume),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _OsdPopupFocusRing extends StatefulWidget {
  final Widget child;
  final double? borderRadius;
  const _OsdPopupFocusRing({required this.child, this.borderRadius});

  @override
  State<_OsdPopupFocusRing> createState() => _OsdPopupFocusRingState();
}

class _OsdPopupFocusRingState extends State<_OsdPopupFocusRing> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isPill = widget.borderRadius != null;
    return Focus(
      canRequestFocus: false,
      onFocusChange: (f) {
        if (_focused != f) setState(() => _focused = f);
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 110),
          ),
          decoration: BoxDecoration(
            shape: isPill ? BoxShape.rectangle : BoxShape.circle,
            borderRadius:
                isPill ? BorderRadius.circular(widget.borderRadius!) : null,
            color: _focused
                ? AppColors.surfaceLift
                : (_hovered
                    ? AppColors.ink.withValues(alpha: 0.08)
                    : Colors.transparent),
            border: Border.all(
              color: _focused ? AppColors.focusRing : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Top-left floating Back button synchronized with OSD visibility.
/// Replaces the old bottom-right "Guía / Catálogo" button with an unobtrusive
/// cinema back control over a soft top scrim.
class OsdTopBackBar extends StatefulWidget {
  final bool visible;
  final VoidCallback onBack;

  const OsdTopBackBar({
    super.key,
    required this.visible,
    required this.onBack,
  });

  @override
  State<OsdTopBackBar> createState() => _OsdTopBackBarState();
}

class _OsdTopBackBarState extends State<OsdTopBackBar> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      child: IgnorePointer(
        ignoring: !widget.visible,
        child: AnimatedOpacity(
          opacity: widget.visible ? 1.0 : 0.0,
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 190),
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  AppColors.canvas.withValues(alpha: 0.72),
                  Colors.transparent,
                ],
              ),
            ),
            child: Align(
              alignment: Alignment.topLeft,
              child: Tooltip(
                message: 'Volver (Esc)',
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  onEnter: (_) => setState(() => _hovered = true),
                  onExit: (_) => setState(() => _hovered = false),
                  child: GestureDetector(
                    onTap: widget.onBack,
                    child: AnimatedContainer(
                      duration: AppMotion.duration(
                        context,
                        const Duration(milliseconds: 120),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: _hovered
                            ? AppColors.ink.withValues(alpha: 0.14)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.arrow_back_rounded,
                            size: 21,
                            color: AppColors.ink,
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Volver',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: AppColors.ink,
                              shadows: [
                                Shadow(color: Colors.black54, blurRadius: 8),
                              ],
                            ),
                          ),
                        ],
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
  }
}

class _OsdVodSeekBar extends ConsumerWidget {
  final ValueChanged<Duration> onSeek;

  const _OsdVodSeekBar({required this.onSeek});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timing = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          position: s.playbackPosition,
          duration: s.playbackDuration,
        ),
      ),
    );
    final durSec = timing.duration.inSeconds.toDouble();
    if (durSec <= 0) return const SizedBox.shrink();
    final posSec = timing.position.inSeconds.toDouble();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Text(
            _fmtOsdDuration(timing.position),
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
              color: AppColors.ink,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ExcludeFocus(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3.5,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 6,
                  ),
                ),
                child: Slider(
                  value: posSec.clamp(0.0, durSec),
                  min: 0.0,
                  max: durSec,
                  activeColor: AppColors.signalAmber,
                  inactiveColor: AppColors.hairlineStrong,
                  onChanged: (v) => onSeek(Duration(seconds: v.round())),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            _fmtOsdDuration(timing.duration),
            style: const TextStyle(
              fontSize: 12,
              fontFeatures: [FontFeature.tabularFigures()],
              color: AppColors.inkSecondary,
            ),
          ),
        ],
      ),
    );
  }

  static String _fmtOsdDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}

class _OsdResolutionBadge extends ConsumerWidget {
  const _OsdResolutionBadge();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final badge = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          res: s.streamMetrics.resolutionBadge,
          fps: s.streamMetrics.fpsBadge,
          isHdr: s.streamMetrics.isHdr,
        ),
      ),
    );
    if (badge.res.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 12),
      child: Text(
        [
          badge.res,
          if (badge.fps.isNotEmpty) badge.fps,
          if (badge.isHdr) 'HDR',
        ].join('  '),
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          fontFeatures: [FontFeature.tabularFigures()],
          color: AppColors.signalAmber,
        ),
      ),
    );
  }
}

class _OsdDiagnosticsLine extends ConsumerWidget {
  const _OsdDiagnosticsLine();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final metrics = ref.watch(
      kromaControllerProvider.select((s) => s.streamMetrics),
    );
    if (metrics.diagnosticsLine.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: StreamQualityDiagnostics(
        metrics: metrics,
        compact: true,
      ),
    );
  }
}
