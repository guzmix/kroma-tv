import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/channel_name_normalizer.dart';
import '../../../data/models/channel.dart';
import '../../../data/models/epg_program.dart';
import '../../../data/models/subtitle_settings.dart';
import '../../../player/iptv_player_controller.dart';
import 'volume_scroll_listener.dart';

/// Live TV stage:
/// Left (~44%): Borderless pure-black 16:9 live video preview
/// Right (~56%): Open editorial program details directly on canvas (zero surrounding card)
class HeroPreviewSection extends StatelessWidget {
  final double height;
  final VoidCallback onEnterMonitorFullscreen;

  const HeroPreviewSection({
    super.key,
    required this.height,
    required this.onEnterMonitorFullscreen,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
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
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: playerW,
                  height: playerH,
                  child: _HeroMiniPlayer(
                    onEnterMonitorFullscreen: onEnterMonitorFullscreen,
                  ),
                ),
              ),
              const SizedBox(width: 26),
              const Expanded(child: _HeroSynopsisContainer()),
            ],
          );
        },
      ),
    );
  }
}

class _HeroMiniPlayer extends ConsumerStatefulWidget {
  final VoidCallback onEnterMonitorFullscreen;

  const _HeroMiniPlayer({required this.onEnterMonitorFullscreen});

  @override
  ConsumerState<_HeroMiniPlayer> createState() => _HeroMiniPlayerState();
}

class _HeroMiniPlayerState extends ConsumerState<_HeroMiniPlayer> {
  final GlobalKey<VideoState> _miniVideoKey = GlobalKey<VideoState>();
  final ValueNotifier<bool> _hoveringNotifier = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _hoveringNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final videoState = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          hasPlayingChannel: s.playingChannel != null,
          subtitleSettings: s.subtitleSettings,
        ),
      ),
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);

    ref.listen<SubtitleSettings>(
      kromaControllerProvider.select((s) => s.subtitleSettings),
      (previous, next) {
        if (previous?.padding != next.padding) {
          _miniVideoKey.currentState?.setSubtitleViewPadding(next.padding);
        }
      },
    );

    return VolumeScrollListener(
      enabled: videoState.hasPlayingChannel,
      onVolumeDelta: ctrl.adjustVolume,
      child: MouseRegion(
        onEnter: (_) => _hoveringNotifier.value = true,
        onExit: (_) => _hoveringNotifier.value = false,
        child: GestureDetector(
          onDoubleTap: () {
            if (videoState.hasPlayingChannel) {
              widget.onEnterMonitorFullscreen();
            }
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Container(
              color: videoState.hasPlayingChannel
                  ? Colors.black
                  : AppColors.surface,
              child: !videoState.hasPlayingChannel
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Sin reproducción activa',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.ink,
                              ),
                            ),
                            SizedBox(height: 5),
                            Text(
                              'Elige un canal en la guía inferior para comenzar.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppColors.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : Stack(
                      fit: StackFit.expand,
                      children: [
                        if (ctrl.hasVideoController)
                          RepaintBoundary(
                            child: Video(
                              key: _miniVideoKey,
                              controller: ctrl.videoController,
                              controls: NoVideoControls,
                              fill: Colors.black,
                              fit: BoxFit.cover,
                              subtitleViewConfiguration: videoState
                                  .subtitleSettings
                                  .toSubtitleViewConfiguration(),
                            ),
                          )
                        else
                          const ColoredBox(color: Colors.black),
                        const _HeroMiniBufferingSpinner(),
                        _HeroMiniHoverControls(
                          hoveringNotifier: _hoveringNotifier,
                          onEnterMonitorFullscreen:
                              widget.onEnterMonitorFullscreen,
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

class _HeroMiniBufferingSpinner extends ConsumerWidget {
  const _HeroMiniBufferingSpinner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isBuffering = ref.watch(
      kromaControllerProvider.select((s) => s.isBuffering),
    );
    if (!isBuffering) return const SizedBox.shrink();
    return const Center(
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: AppColors.ink,
      ),
    );
  }
}

class _HeroMiniHoverControls extends ConsumerWidget {
  final ValueNotifier<bool> hoveringNotifier;
  final VoidCallback onEnterMonitorFullscreen;

  const _HeroMiniHoverControls({
    required this.hoveringNotifier,
    required this.onEnterMonitorFullscreen,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bar = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          channelName: s.playingChannel?.name ?? '',
          resolutionBadge: s.streamMetrics.resolutionBadge,
          fpsBadge: s.streamMetrics.fpsBadge,
          isMuted: s.isMuted,
        ),
      ),
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);

    return ValueListenableBuilder<bool>(
      valueListenable: hoveringNotifier,
      builder: (context, hovering, child) {
        return IgnorePointer(
          ignoring: !hovering,
          child: AnimatedOpacity(
            opacity: hovering ? 1.0 : 0.0,
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 150),
            ),
            child: child,
          ),
        );
      },
      child: Align(
        alignment: Alignment.bottomCenter,
        child: MiniPlayerControlBar(
          channelName: bar.channelName,
          resolutionBadge: bar.resolutionBadge,
          fpsBadge: bar.fpsBadge,
          isMuted: bar.isMuted,
          onStop: () => ctrl.stopLivePlayback(showFeedback: true),
          onToggleMute: ctrl.toggleMute,
          onVideoOnly: () => ctrl.toggleGuide(false),
          onEnterMonitorFullscreen: onEnterMonitorFullscreen,
        ),
      ),
    );
  }
}

class _HeroSynopsisContainer extends ConsumerWidget {
  const _HeroSynopsisContainer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          highlightedChannel: s.highlightedChannel,
          playingChannel: s.playingChannel,
          selectedProgram: s.selectedProgram,
          resolutionBadge: s.streamMetrics.resolutionBadge,
          fpsBadge: s.streamMetrics.fpsBadge,
        ),
      ),
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final channel = info.highlightedChannel ?? info.playingChannel;

    return _ProgramSynopsisPanel(
      channel: channel,
      program: info.selectedProgram,
      isPlayingThisChannel:
          channel != null && info.playingChannel?.id == channel.id,
      liveResolutionBadge: info.resolutionBadge,
      liveFpsBadge: info.fpsBadge,
      onToggleFavorite:
          channel != null ? () => ctrl.toggleFavorite(channel) : null,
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
              program!.title,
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
            Expanded(
              child: SingleChildScrollView(
                child: Text(
                  (program!.description != null &&
                          program!.description!.trim().isNotEmpty)
                      ? program!.description!.trim()
                      : 'Sin sinopsis en la guía.',
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.48,
                    color: AppColors.inkSecondary,
                  ),
                ),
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
              memCacheWidth: 96,
              memCacheHeight: 68,
              maxWidthDiskCache: 128,
              maxHeightDiskCache: 96,
              fadeInDuration: Duration.zero,
              filterQuality: FilterQuality.low,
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

