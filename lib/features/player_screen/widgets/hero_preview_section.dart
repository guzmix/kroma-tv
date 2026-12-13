import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/channel_name_normalizer.dart';
import '../../../data/models/channel.dart';
import '../../../data/models/epg_program.dart';
import '../../../player/iptv_player_controller.dart';

/// Top half of the main workspace:
/// Left (~46%): Live rounded 16:9 Mini-Reproductor
/// Right (~54%): Highlighted channel & program details with live progress bar and synopsis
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
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      color: AppColors.bgVoid,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // LEFT: Live Mini-Reproductor (46%)
          Expanded(
            flex: 46,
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
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    decoration: BoxDecoration(
                      color: AppColors.bgPanel,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: state.playingChannel != null
                            ? AppColors.borderStrong
                            : AppColors.borderSubtle,
                      ),
                    ),
                    child: state.playingChannel == null
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(20),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'No se está reproduciendo nada',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  SizedBox(height: 6),
                                  Text(
                                    'Selecciona un canal haciendo clic en la lista inferior.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : Stack(
                            fit: StackFit.expand,
                            children: [
                              Container(
                                color: Colors.black,
                                child: Video(
                                  controller: ctrl.videoController,
                                  controls: NoVideoControls,
                                  fill: Colors.black,
                                ),
                              ),
                              if (state.isBuffering)
                                const Center(
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: AppColors.accentCyan,
                                  ),
                                ),
                              // Subtle bottom mini-player hover bar
                              AnimatedOpacity(
                                opacity: _hoveringPlayer ? 1.0 : 0.0,
                                duration: const Duration(milliseconds: 160),
                                child: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Colors.transparent,
                                          Colors.black.withValues(alpha: 0.85),
                                        ],
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            [
                                              state.playingChannel!.name,
                                              if (state.streamMetrics
                                                  .resolutionBadge.isNotEmpty)
                                                state.streamMetrics
                                                    .resolutionBadge,
                                              if (state.streamMetrics.fpsBadge
                                                  .isNotEmpty)
                                                state.streamMetrics.fpsBadge,
                                            ].join(' · '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: state.isMuted
                                              ? 'Activar sonido'
                                              : 'Silenciar',
                                          icon: Icon(
                                            state.isMuted
                                                ? Icons.volume_off_rounded
                                                : Icons.volume_up_rounded,
                                            size: 18,
                                            color: Colors.white,
                                          ),
                                          visualDensity: VisualDensity.compact,
                                          onPressed: ctrl.toggleMute,
                                        ),
                                        IconButton(
                                          tooltip: 'Solo vídeo en ventana (G)',
                                          icon: const Icon(
                                            Icons.fit_screen_rounded,
                                            size: 19,
                                            color: AppColors.textPrimary,
                                          ),
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () => ctrl.toggleGuide(false),
                                        ),
                                        IconButton(
                                          tooltip:
                                              'Pantalla completa del monitor (F11)',
                                          icon: const Icon(
                                            Icons.fullscreen_rounded,
                                            size: 21,
                                            color: AppColors.accentCyan,
                                          ),
                                          visualDensity: VisualDensity.compact,
                                          onPressed:
                                              widget.onEnterMonitorFullscreen,
                                        ),
                                      ],
                                    ),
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

          const SizedBox(width: 14),

          // RIGHT: Channel & Live/Selected Program Info Card (54%)
          Expanded(
            flex: 54,
            child: _ProgramSynopsisCard(
              channel: channel,
              program: program,
              isPlayingThisChannel:
                  channel != null && state.playingChannel?.id == channel.id,
              liveResolutionBadge: state.streamMetrics.resolutionBadge,
              onToggleFavorite:
                  channel != null ? () => ctrl.toggleFavorite(channel) : null,
              onPlayOrExpand: channel != null
                  ? () => ctrl.activateChannelTwoStep(channel, program: program)
                  : null,
              onEnterMonitorFullscreen: channel != null
                  ? () async {
                      if (state.playingChannel?.id != channel.id) {
                        await ctrl.playChannel(
                          channel,
                          keepGuideOpen: false,
                          selectedProgram: program,
                        );
                      }
                      widget.onEnterMonitorFullscreen();
                    }
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProgramSynopsisCard extends StatelessWidget {
  final Channel? channel;
  final EpgProgram? program;
  final bool isPlayingThisChannel;
  final String liveResolutionBadge;
  final VoidCallback? onToggleFavorite;
  final VoidCallback? onPlayOrExpand;
  final VoidCallback? onEnterMonitorFullscreen;

  const _ProgramSynopsisCard({
    required this.channel,
    required this.program,
    required this.isPlayingThisChannel,
    required this.liveResolutionBadge,
    required this.onToggleFavorite,
    required this.onPlayOrExpand,
    required this.onEnterMonitorFullscreen,
  });

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final ch = channel;

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      decoration: BoxDecoration(
        color: AppColors.bgPanel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: ch == null
          ? const Center(
              child: Text(
                'Selecciona un canal o programa en la guía para ver su información',
                style: TextStyle(color: AppColors.textMuted, fontSize: 13),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Channel Identity Row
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
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _QualityTag(
                                (isPlayingThisChannel &&
                                        liveResolutionBadge.isNotEmpty)
                                    ? liveResolutionBadge
                                    : (ChannelNameNormalizer
                                            .extractBadgeFromName(ch.name) ??
                                        'LIVE'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            ch.groupName.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              letterSpacing: 0.5,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (onPlayOrExpand != null)
                      TextButton.icon(
                        onPressed: onPlayOrExpand,
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.textPrimary,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                        ),
                        icon: Icon(
                          isPlayingThisChannel
                              ? Icons.fit_screen_rounded
                              : Icons.play_arrow_rounded,
                          size: 18,
                          color: AppColors.accentCyan,
                        ),
                        label: Text(
                          isPlayingThisChannel ? 'Solo vídeo (G)' : 'Ver',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (isPlayingThisChannel && onEnterMonitorFullscreen != null)
                      IconButton(
                        tooltip: 'Pantalla completa del monitor (F11)',
                        icon: const Icon(
                          Icons.fullscreen_rounded,
                          size: 20,
                          color: AppColors.accentCyan,
                        ),
                        onPressed: onEnterMonitorFullscreen,
                      ),
                    IconButton(
                      tooltip: ch.isFavorite
                          ? 'Quitar de favoritos'
                          : 'Añadir a favoritos',
                      icon: Icon(
                        ch.isFavorite
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 20,
                        color: ch.isFavorite
                            ? AppColors.accentLive
                            : AppColors.textMuted,
                      ),
                      onPressed: onToggleFavorite,
                    ),
                  ],
                ),

                const SizedBox(height: 12),

                if (program != null) ...[
                  Text(
                    program!.isLiveAt(now)
                        ? 'REPRODUCIENDO AHORA'
                        : 'PROGRAMA SELECCIONADO',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: AppColors.accentCyan,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    program!.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(
                        program!.timeRangeLabel,
                        style: const TextStyle(
                          fontSize: 12,
                          fontFeatures: [FontFeature.tabularFigures()],
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        program!.isLiveAt(now)
                            ? 'Quedan ${((program!.endUtcMs - now.toUtc().millisecondsSinceEpoch) / 60000).ceil().clamp(1, 999)} min'
                            : '${program!.durationMinutes} min',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.accentCyan,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: program!.isLiveAt(now)
                          ? program!.progressAt(now)
                          : 0.0,
                      minHeight: 4,
                      backgroundColor: AppColors.borderSubtle,
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        AppColors.accentCyan,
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
                            : 'Sin sinopsis disponible en la guía EPG para esta emisión.',
                        style: const TextStyle(
                          fontSize: 12.5,
                          height: 1.42,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ] else ...[
                  const Text(
                    'EMISIÓN EN DIRECTO',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: AppColors.accentCyan,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    ch.name,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Sin información EPG para este canal en este horario. Haz clic en el canal para verlo en el mini-reproductor o doble clic para pantalla completa.',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: AppColors.textMuted,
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

    return Container(
      width: 48,
      height: 36,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.bgElevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: (logoUrl != null && logoUrl!.startsWith('http'))
          ? CachedNetworkImage(
              imageUrl: logoUrl!,
              fit: BoxFit.contain,
              errorWidget: (_, _, _) => Center(
                child: Text(
                  initials,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            )
          : Center(
              child: Text(
                initials,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
    );
  }
}

class _QualityTag extends StatelessWidget {
  final String label;
  const _QualityTag(this.label);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.bgElevated,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: AppColors.borderStrong),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: AppColors.textSecondary,
        ),
      ),
    );
  }
}
