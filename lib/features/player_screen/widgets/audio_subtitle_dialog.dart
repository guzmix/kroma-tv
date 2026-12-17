import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/subtitle_appearance.dart';
import '../../../data/models/vod_audio_subtitle_pref.dart';
import '../../../data/models/vod_item.dart';
import '../../../player/iptv_player_controller.dart';

/// Unified VOD Audio & Subtitles dialog for Movies & Series.
/// Features 3 quick presets at the top + manual Audio & Subtitles selectors below.
/// Fully navigable with TV D-Pad (`TvFocusable`) and mouse.
class AudioSubtitleDialog extends ConsumerWidget {
  final Tracks? tracksOverride;
  final Track? activeTrackOverride;
  final String? seriesNameOverride;
  final SeriesAudioSubtitlePref? savedSeriesPrefOverride;
  final SubtitleAppearance? subtitleAppearanceOverride;
  final ValueChanged<VodAudioSubtitlePreset>? onSelectPresetOverride;
  final ValueChanged<AudioTrack>? onSelectAudioOverride;
  final ValueChanged<SubtitleTrack>? onSelectSubtitleOverride;
  final ValueChanged<SubtitleAppearance>? onChangeSubtitleAppearanceOverride;

  const AudioSubtitleDialog({
    super.key,
    this.tracksOverride,
    this.activeTrackOverride,
    this.seriesNameOverride,
    this.savedSeriesPrefOverride,
    this.subtitleAppearanceOverride,
    this.onSelectPresetOverride,
    this.onSelectAudioOverride,
    this.onSelectSubtitleOverride,
    this.onChangeSubtitleAppearanceOverride,
  });

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.74),
      builder: (_) => const AudioSubtitleDialog(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final KromaAppState? state = tracksOverride == null
        ? ref.watch(kromaControllerProvider)
        : null;
    final KromaController? ctrl = tracksOverride == null
        ? ref.read(kromaControllerProvider.notifier)
        : null;

    final tracks = tracksOverride ?? state?.availableTracks ?? const Tracks();
    final activeTrack = activeTrackOverride ?? state?.activeTrack ?? const Track();
    final isSeries = seriesNameOverride != null ||
        state?.playingVod?.contentType == MediaContentType.series;
    final seriesName = seriesNameOverride ??
        (isSeries
            ? (state?.playingVod?.seriesName ?? state?.playingVod?.cleanTitle)
            : null);
    final savedPref = savedSeriesPrefOverride ?? state?.activeSeriesAudioPref;
    final subtitleAppearance = subtitleAppearanceOverride ??
        state?.subtitleAppearance ??
        const SubtitleAppearance();

    final audioTracks = VodTrackMatcher.realAudioTracks(tracks.audio);
    final subTracks = VodTrackMatcher.realSubtitleTracks(tracks.subtitle);
    final activePreset =
        savedPref?.preset ?? VodTrackMatcher.detectActivePreset(activeTrack);
    final subDisabled =
        activeTrack.subtitle.id == 'no' || activeTrack.subtitle.id.isEmpty;

    final screen = MediaQuery.sizeOf(context);
    final modalW = (screen.width - 40).clamp(320.0, 680.0);
    final modalH = (screen.height - 32).clamp(340.0, 650.0);

    Future<void> handlePreset(VodAudioSubtitlePreset preset) async {
      if (onSelectPresetOverride != null) {
        onSelectPresetOverride!(preset);
      } else {
        await ctrl?.applyVodAudioSubtitlePreset(preset);
      }
      if (context.mounted) Navigator.of(context).pop();
    }

    Future<void> handleAudio(AudioTrack track) async {
      if (onSelectAudioOverride != null) {
        onSelectAudioOverride!(track);
      } else {
        await ctrl?.setAudioTrack(track);
      }
    }

    Future<void> handleSubtitle(SubtitleTrack track) async {
      if (onSelectSubtitleOverride != null) {
        onSelectSubtitleOverride!(track);
      } else {
        await ctrl?.setSubtitleTrack(track);
      }
    }

    Future<void> handleAppearance(SubtitleAppearance next) async {
      if (onChangeSubtitleAppearanceOverride != null) {
        onChangeSubtitleAppearanceOverride!(next);
      } else {
        await ctrl?.updateSubtitleAppearance(next);
      }
    }

    return Center(
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.escape ||
                  event.logicalKey == LogicalKeyboardKey.goBack)) {
            Navigator.of(context).pop();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: modalW,
            constraints: BoxConstraints(maxHeight: modalH),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.hairlineStrong),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.72),
                  blurRadius: 36,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Header
                Container(
                  padding: const EdgeInsets.fromLTRB(22, 16, 14, 14),
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: AppColors.hairline),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.subtitles_rounded,
                        size: 20,
                        color: AppColors.signalAmber,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'Audio y subtítulos',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                              ),
                            ),
                            if (seriesName != null && seriesName.isNotEmpty)
                              Text(
                                'Preferencia guardada automáticamente para $seriesName',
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
                        tooltip: 'Cerrar',
                        icon: const Icon(Icons.close_rounded, size: 20),
                        color: AppColors.inkSecondary,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),

                // Scrollable Body: Presets + Manual Selectors
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'OPCIONES PREDETERMINADAS',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                            color: AppColors.inkMuted,
                          ),
                        ),
                        const SizedBox(height: 8),
                        FocusTraversalGroup(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var i = 0;
                                  i < VodAudioSubtitlePreset.values.length;
                                  i++) ...[
                                if (i > 0) const SizedBox(height: 6),
                                _PresetOptionTile(
                                  preset: VodAudioSubtitlePreset.values[i],
                                  selected: activePreset ==
                                      VodAudioSubtitlePreset.values[i],
                                  autofocus: activePreset != null
                                      ? activePreset ==
                                          VodAudioSubtitlePreset.values[i]
                                      : i == 0,
                                  onTap: () => handlePreset(
                                    VodAudioSubtitlePreset.values[i],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),

                        const SizedBox(height: 18),
                        const Divider(height: 1, color: AppColors.hairline),
                        const SizedBox(height: 14),

                        // Manual Audio & Subtitles Columns
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: FocusTraversalGroup(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'PISTA DE AUDIO',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.1,
                                        color: AppColors.inkMuted,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    if (audioTracks.isEmpty)
                                      const Padding(
                                        padding:
                                            EdgeInsets.symmetric(vertical: 8),
                                        child: Text(
                                          'Pista única del vídeo',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: AppColors.inkMuted,
                                          ),
                                        ),
                                      )
                                    else
                                      for (final track in audioTracks)
                                        _ManualTrackTile(
                                          label: VodTrackMatcher
                                              .formatAudioTrackLabel(track),
                                          selected:
                                              activeTrack.audio.id == track.id,
                                          onTap: () => handleAudio(track),
                                        ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: FocusTraversalGroup(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'SUBTÍTULOS',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.1,
                                        color: AppColors.inkMuted,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    _ManualTrackTile(
                                      label: 'Desactivados',
                                      selected: subDisabled,
                                      onTap: () =>
                                          handleSubtitle(SubtitleTrack.no()),
                                    ),
                                    if (subTracks.isEmpty)
                                      const Padding(
                                        padding: EdgeInsets.only(
                                          top: 6,
                                          left: 10,
                                        ),
                                        child: Text(
                                          'Sin pistas de subtítulos en este vídeo',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: AppColors.inkMuted,
                                          ),
                                        ),
                                      )
                                    else
                                      for (final track in subTracks)
                                        _ManualTrackTile(
                                          label: VodTrackMatcher
                                              .formatSubtitleTrackLabel(track),
                                          selected:
                                              activeTrack.subtitle.id ==
                                                  track.id,
                                          onTap: () => handleSubtitle(track),
                                        ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 18),
                        const Divider(height: 1, color: AppColors.hairline),
                        const SizedBox(height: 14),

                        // Device-local Subtitle Appearance controls (live mpv / libass)
                        const Text(
                          'ASPECTO DE SUBTÍTULOS (ESTE DISPOSITIVO)',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                            color: AppColors.inkMuted,
                          ),
                        ),
                        const SizedBox(height: 10),
                        _AppearanceOptionRow(
                          label: 'Estilo',
                          children: [
                            for (final style in SubtitleStylePreset.values)
                              _AppearanceChoiceChip(
                                label: style.label,
                                selected: subtitleAppearance.style == style,
                                previewBadge: _StyleMiniPreview(style: style),
                                onTap: () => handleAppearance(
                                  subtitleAppearance.copyWith(style: style),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _AppearanceOptionRow(
                          label: 'Tamaño',
                          children: [
                            for (final size in SubtitleSizePreset.values)
                              _AppearanceChoiceChip(
                                label: size.label,
                                selected: subtitleAppearance.size == size,
                                onTap: () => handleAppearance(
                                  subtitleAppearance.copyWith(size: size),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _AppearanceOptionRow(
                          label: 'Posición',
                          children: [
                            for (final pos in SubtitlePositionPreset.values)
                              _AppearanceChoiceChip(
                                label: pos.label,
                                selected: subtitleAppearance.position == pos,
                                onTap: () => handleAppearance(
                                  subtitleAppearance.copyWith(position: pos),
                                ),
                              ),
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
    );
  }
}

class _PresetOptionTile extends StatelessWidget {
  final VodAudioSubtitlePreset preset;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;

  const _PresetOptionTile({
    required this.preset,
    required this.selected,
    required this.autofocus,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, highlighted, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: focused
              ? AppColors.surfaceLift
              : (selected
                  ? AppColors.signalAmber.withValues(alpha: 0.12)
                  : (highlighted
                      ? AppColors.ink.withValues(alpha: 0.05)
                      : AppColors.canvas.withValues(alpha: 0.55))),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: focused
                ? AppColors.focusRing
                : (selected
                    ? AppColors.signalAmber.withValues(alpha: 0.55)
                    : AppColors.hairline),
            width: focused ? 1.8 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 18,
              color: selected ? AppColors.signalAmber : AppColors.inkMuted,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    preset.title,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight:
                          (selected || focused) ? FontWeight.w700 : FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    preset.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ManualTrackTile extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ManualTrackTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: TvFocusable(
        onTap: onTap,
        builder: (context, highlighted, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: focused
                ? AppColors.surfaceLift
                : (selected
                    ? AppColors.ink.withValues(alpha: 0.08)
                    : (highlighted
                        ? AppColors.ink.withValues(alpha: 0.04)
                        : Colors.transparent)),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: focused ? AppColors.focusRing : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected ? Icons.check_rounded : Icons.circle_outlined,
                size: 14,
                color: selected ? AppColors.signalAmber : AppColors.inkMuted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.8,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected || focused
                        ? AppColors.ink
                        : AppColors.inkSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AppearanceOptionRow extends StatelessWidget {
  final String label;
  final List<Widget> children;

  const _AppearanceOptionRow({
    required this.label,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return FocusTraversalGroup(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.inkSecondary,
              ),
            ),
          ),
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: children,
            ),
          ),
        ],
      ),
    );
  }
}

class _AppearanceChoiceChip extends StatelessWidget {
  final String label;
  final bool selected;
  final Widget? previewBadge;
  final VoidCallback onTap;

  const _AppearanceChoiceChip({
    required this.label,
    required this.selected,
    this.previewBadge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      onTap: onTap,
      builder: (context, highlighted, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: focused
              ? AppColors.surfaceLift
              : (selected
                  ? AppColors.signalAmber.withValues(alpha: 0.16)
                  : (highlighted
                      ? AppColors.ink.withValues(alpha: 0.06)
                      : AppColors.canvas.withValues(alpha: 0.55))),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: focused
                ? AppColors.focusRing
                : (selected
                    ? AppColors.signalAmber.withValues(alpha: 0.65)
                    : AppColors.hairline),
            width: focused ? 1.8 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (previewBadge != null) ...[
              previewBadge!,
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight:
                    (selected || focused) ? FontWeight.w700 : FontWeight.w500,
                color: selected || focused
                    ? AppColors.ink
                    : AppColors.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StyleMiniPreview extends StatelessWidget {
  final SubtitleStylePreset style;

  const _StyleMiniPreview({required this.style});

  @override
  Widget build(BuildContext context) {
    final isBoxed = style == SubtitleStylePreset.boxed;
    final textColor = style == SubtitleStylePreset.cinemaYellow
        ? const Color(0xFFFFE875)
        : Colors.white;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: isBoxed
            ? Colors.black.withValues(alpha: 0.85)
            : Colors.black.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        'Aa',
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: textColor,
          shadows: isBoxed
              ? null
              : const [
                  Shadow(color: Colors.black, blurRadius: 2, offset: Offset(0, 1)),
                ],
        ),
      ),
    );
  }
}
