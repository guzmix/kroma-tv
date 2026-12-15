import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/channel_name_normalizer.dart';
import '../../../core/utils/epg_title_normalizer.dart';
import '../../../data/models/channel.dart';
import '../../../data/models/epg_program.dart';
import '../../../player/iptv_player_controller.dart';
import 'volume_scroll_listener.dart';

/// Live TV stage:
/// Left (~44%): Borderless pure-black 16:9 live video preview
/// Right (~56%): Open editorial program details directly on canvas (zero surrounding card)
class HeroPreviewSection extends ConsumerStatefulWidget {
  final double height;
  final VoidCallback onEnterMonitorFullscreen;

  const HeroPreviewSection({
    super.key,
    required this.height,
    required this.onEnterMonitorFullscreen,
  });

  @override
  ConsumerState<HeroPreviewSection> createState() => _HeroPreviewSectionState();
}

class _HeroPreviewSectionState extends ConsumerState<HeroPreviewSection> {
  bool _hoveringPlayer = false;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);

    final channel = state.highlightedChannel ?? state.playingChannel;
    final program = state.selectedProgram;

    return Container(
      height: widget.height,
      padding: const EdgeInsets.fromLTRB(20, 12, 24, 12),
      color: AppColors.canvas,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Exact 16:9 mini-player width from available height (no black pillarbox bars),
          // capped at 55% of hero width so the synopsis always stays roomy.
          final idealW = constraints.maxHeight * (16 / 9);
          final maxW = constraints.maxWidth * 0.55;
          final playerW = idealW > maxW ? maxW : idealW;
          final playerH = playerW * 9 / 16;

          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // LEFT: Exact 16:9 Borderless Live Video Preview
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: playerW,
                  height: playerH,
                  child: VolumeScrollListener(
                    enabled: state.playingChannel != null,
                    onVolumeDelta: ctrl.adjustVolume,
                    child: MouseRegion(
                      onEnter: (_) => setState(() => _hoveringPlayer = true),
                      onExit: (_) => setState(() => _hoveringPlayer = false),
                      child: GestureDetector(
                        onDoubleTap: () {
                          if (state.playingChannel != null) {
                            widget.onEnterMonitorFullscreen();
                          }
                        },
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            color: state.playingChannel != null
                                ? Colors.black
                                : AppColors.surface,
                            child: state.playingChannel == null
                                ? _LivePreviewEmptyState(
                                    channel: channel,
                                    onPlay: channel == null
                                        ? null
                                        : () => ctrl.playChannel(
                                              channel,
                                              keepGuideOpen: true,
                                            ),
                                  )
                                : Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Video(
                                        controller: ctrl.videoController,
                                        controls: NoVideoControls,
                                        fill: Colors.black,
                                        fit: BoxFit.cover,
                                      ),
                                      if (state.isBuffering)
                                        const Center(
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: AppColors.ink,
                                          ),
                                        ),
                                      AnimatedOpacity(
                                        opacity: _hoveringPlayer ? 1.0 : 0.0,
                                        duration:
                                            const Duration(milliseconds: 150),
                                        child: Align(
                                          alignment: Alignment.bottomCenter,
                                          child: MiniPlayerControlBar(
                                            channelName:
                                                state.playingChannel!.name,
                                            resolutionBadge: state
                                                .streamMetrics.resolutionBadge,
                                            fpsBadge:
                                                state.streamMetrics.fpsBadge,
                                            isMuted: state.isMuted,
                                            onStop: () => ctrl.stopLivePlayback(
                                              showFeedback: true,
                                            ),
                                            onToggleMute: ctrl.toggleMute,
                                            onVideoOnly: () =>
                                                ctrl.toggleGuide(false),
                                            onEnterMonitorFullscreen: widget
                                                .onEnterMonitorFullscreen,
                                          ),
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

              const SizedBox(width: 26),

              // RIGHT: Unboxed Program Synopsis directly on canvas (no redundant playback buttons)
              Expanded(
                child: _ProgramSynopsisPanel(
                  channel: channel,
                  program: program,
                  isPlayingThisChannel:
                      channel != null && state.playingChannel?.id == channel.id,
                  liveResolutionBadge: state.streamMetrics.resolutionBadge,
                  liveFpsBadge: state.streamMetrics.fpsBadge,
                  onToggleFavorite: channel != null
                      ? () => ctrl.toggleFavorite(channel)
                      : null,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _LivePreviewEmptyState extends StatelessWidget {
  final Channel? channel;
  final VoidCallback? onPlay;

  const _LivePreviewEmptyState({
    required this.channel,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    final ch = channel;
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.15),
              radius: 1.15,
              colors: [Color(0xFF252832), AppColors.canvas],
            ),
          ),
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 70,
                  height: 70,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.045),
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.hairlineStrong),
                  ),
                  child: ch != null &&
                          ch.logoUrl != null &&
                          ch.logoUrl!.startsWith('http')
                      ? CachedNetworkImage(
                          imageUrl: ch.logoUrl!,
                          fit: BoxFit.contain,
                          errorWidget: (_, _, _) => Icon(
                            Icons.live_tv_rounded,
                            color: AppColors.ink.withValues(alpha: 0.7),
                            size: 32,
                          ),
                        )
                      : Icon(
                          Icons.live_tv_rounded,
                          color: AppColors.ink.withValues(alpha: 0.7),
                          size: 32,
                        ),
                ),
                const SizedBox(height: 10),
                Text(
                  ch?.name ?? 'Sin reproducción activa',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  ch == null
                      ? 'Selecciona un canal en la guía para empezar.'
                      : 'Canal ${ch.channelNumber} · listo para ver',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.inkMuted,
                  ),
                ),
                if (onPlay != null) ...[
                  const SizedBox(height: 12),
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: FilledButton.icon(
                      onPressed: onPlay,
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: const Text('Ver en directo'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ProgramSynopsisPanel extends StatelessWidget {
  final Channel? channel;
  final EpgProgram? program;
  final bool isPlayingThisChannel;
  final String liveResolutionBadge;
  final String liveFpsBadge;
  final VoidCallback? onToggleFavorite;

  const _ProgramSynopsisPanel({
    required this.channel,
    required this.program,
    required this.isPlayingThisChannel,
    required this.liveResolutionBadge,
    required this.liveFpsBadge,
    required this.onToggleFavorite,
  });

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final ch = channel;

    if (ch == null) {
      return const Align(
        alignment: Alignment.centerLeft,
        child: Text(
          'Selecciona un canal o programa en la guía para consultar su información.',
          style: TextStyle(color: AppColors.inkMuted, fontSize: 13),
        ),
      );
    }

    final qualityText = (isPlayingThisChannel && liveResolutionBadge.isNotEmpty)
        ? liveResolutionBadge
        : ChannelNameNormalizer.extractBadgeFromName(ch.name);
    final isLiveProg = program != null && program!.isLiveAt(now);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 660),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Unboxed Channel Identity Strip + Quiet Ghost Controls
          Row(
            children: [
              _HeroLogo(logoUrl: ch.logoUrl, name: ch.name),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            ch.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                        if (qualityText != null && qualityText.isNotEmpty) ...[
                          const SizedBox(width: 10),
                          Text(
                            qualityText,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: isPlayingThisChannel
                                  ? AppColors.signalAmber
                                  : AppColors.inkMuted,
                            ),
                          ),
                        ],
                        if (isPlayingThisChannel &&
                            liveFpsBadge.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Text(
                            liveFpsBadge,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.inkMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(
                      ch.groupName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: ch.isFavorite
                    ? 'Quitar de favoritos'
                    : 'Añadir a favoritos',
                icon: Icon(
                  ch.isFavorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  size: 18,
                  color: ch.isFavorite
                      ? AppColors.onAirRed
                      : AppColors.inkMuted,
                ),
                visualDensity: VisualDensity.compact,
                onPressed: onToggleFavorite,
              ),
            ],
          ),

          const SizedBox(height: 12),

          if (program != null) ...[
            Text(
              EpgTitleNormalizer.normalize(program!.title),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.35,
                height: 1.18,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (isLiveProg) ...[
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(right: 7),
                    decoration: const BoxDecoration(
                      color: AppColors.onAirRed,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
                Text(
                  program!.timeRangeLabel,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: AppColors.inkSecondary,
                  ),
                ),
                const Spacer(),
                Text(
                  isLiveProg
                      ? 'Quedan ${((program!.endUtcMs - now.toUtc().millisecondsSinceEpoch) / 60000).ceil().clamp(1, 999)} min'
                      : '${program!.durationMinutes} min',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isLiveProg ? FontWeight.w600 : FontWeight.w400,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: isLiveProg
                        ? AppColors.signalAmber
                        : AppColors.inkMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: isLiveProg ? program!.progressAt(now) : 0.0,
                minHeight: 2.5,
                backgroundColor: AppColors.hairline,
                valueColor: const AlwaysStoppedAnimation<Color>(
                  AppColors.signalAmber,
                ),
              ),
            ),
            const SizedBox(height: 10),
            if (program!.category != null &&
                program!.category!.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadii.small),
                  border: Border.all(color: AppColors.hairline),
                ),
                child: Text(
                  program!.category!.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: AppColors.inkSecondary,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              (program!.description != null &&
                      program!.description!.trim().isNotEmpty)
                  ? program!.description!.trim()
                  : 'Sin sinopsis en la guía.',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                height: 1.48,
                color: AppColors.inkSecondary,
              ),
            ),
          ] else ...[
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  margin: const EdgeInsets.only(right: 7),
                  decoration: const BoxDecoration(
                    color: AppColors.onAirRed,
                    shape: BoxShape.circle,
                  ),
                ),
                const Text(
                  'En emisión',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: AppColors.inkSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              ch.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.35,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Sin guía EPG para este horario. Pulsa Enter o haz clic para reproducir.',
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: AppColors.inkMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _HeroLogo extends StatelessWidget {
  final String? logoUrl;
  final String name;

  const _HeroLogo({required this.logoUrl, required this.name});

  @override
  Widget build(BuildContext context) {
    final initials = name.trim().isEmpty
        ? 'TV'
        : name.trim().substring(0, name.trim().length >= 2 ? 2 : 1).toUpperCase();

    return SizedBox(
      width: 40,
      height: 28,
      child: (logoUrl != null && logoUrl!.startsWith('http'))
          ? CachedNetworkImage(
              imageUrl: logoUrl!,
              fit: BoxFit.contain,
              errorWidget: (_, _, _) => _fallback(initials),
            )
          : _fallback(initials),
    );
  }

  Widget _fallback(String initials) => Center(
        child: Text(
          initials,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: AppColors.inkMuted,
          ),
        ),
      );
}

class MiniPlayerControlBar extends StatelessWidget {
  final String channelName;
  final String resolutionBadge;
  final String fpsBadge;
  final bool isMuted;
  final VoidCallback onStop;
  final VoidCallback onToggleMute;
  final VoidCallback onVideoOnly;
  final VoidCallback onEnterMonitorFullscreen;

  const MiniPlayerControlBar({
    super.key,
    required this.channelName,
    this.resolutionBadge = '',
    this.fpsBadge = '',
    required this.isMuted,
    required this.onStop,
    required this.onToggleMute,
    required this.onVideoOnly,
    required this.onEnterMonitorFullscreen,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 18, 8, 6),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            Colors.black.withValues(alpha: 0.84),
          ],
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    channelName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                if (resolutionBadge.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Text(
                    resolutionBadge,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.signalAmber,
                    ),
                  ),
                ],
                if (fpsBadge.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Text(
                    fpsBadge,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.inkSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: 'Parar vídeo',
            icon: const Icon(
              Icons.stop_rounded,
              size: 19,
              color: AppColors.ink,
            ),
            visualDensity: VisualDensity.compact,
            onPressed: onStop,
          ),
          IconButton(
            tooltip: isMuted ? 'Activar sonido' : 'Silenciar',
            icon: Icon(
              isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
              size: 18,
              color: AppColors.ink,
            ),
            visualDensity: VisualDensity.compact,
            onPressed: onToggleMute,
          ),
          IconButton(
            tooltip: 'Solo vídeo (G)',
            icon: const Icon(
              Icons.fit_screen_rounded,
              size: 18,
              color: AppColors.ink,
            ),
            visualDensity: VisualDensity.compact,
            onPressed: onVideoOnly,
          ),
          IconButton(
            tooltip: 'Pantalla completa (F11)',
            icon: const Icon(
              Icons.fullscreen_rounded,
              size: 20,
              color: AppColors.ink,
            ),
            visualDensity: VisualDensity.compact,
            onPressed: onEnterMonitorFullscreen,
          ),
        ],
      ),
    );
  }
}

