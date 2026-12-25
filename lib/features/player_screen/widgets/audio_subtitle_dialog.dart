import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/stremio_addon.dart';
import '../../../data/models/subtitle_settings.dart';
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
  final SubtitleSettings? subtitleSettingsOverride;
  final bool? externalPlaybackOverride;
  final List<StremioSubtitleSource>? externalSubtitlesOverride;
  final bool? externalSubtitlesLoadingOverride;
  final String? externalSubtitlesErrorOverride;
  final String? activeExternalSubtitleIdOverride;
  final String? externalSubtitleApplyErrorOverride;
  final ValueChanged<VodAudioSubtitlePreset>? onSelectPresetOverride;
  final ValueChanged<AudioTrack>? onSelectAudioOverride;
  final ValueChanged<SubtitleTrack>? onSelectSubtitleOverride;
  final ValueChanged<StremioSubtitleSource>? onSelectExternalSubtitleOverride;
  final VoidCallback? onRetryExternalSubtitlesOverride;
  final ValueChanged<SubtitleSettings>? onChangeSubtitleSettingsOverride;

  const AudioSubtitleDialog({
    super.key,
    this.tracksOverride,
    this.activeTrackOverride,
    this.seriesNameOverride,
    this.savedSeriesPrefOverride,
    this.subtitleSettingsOverride,
    this.externalPlaybackOverride,
    this.externalSubtitlesOverride,
    this.externalSubtitlesLoadingOverride,
    this.externalSubtitlesErrorOverride,
    this.activeExternalSubtitleIdOverride,
    this.externalSubtitleApplyErrorOverride,
    this.onSelectPresetOverride,
    this.onSelectAudioOverride,
    this.onSelectSubtitleOverride,
    this.onSelectExternalSubtitleOverride,
    this.onRetryExternalSubtitlesOverride,
    this.onChangeSubtitleSettingsOverride,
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
    final dialogState = tracksOverride == null
        ? ref.watch(
            kromaControllerProvider.select(
              (s) => (
                availableTracks: s.availableTracks,
                activeTrack: s.activeTrack,
                playingVod: s.playingVod,
                activeSeriesAudioPref: s.activeSeriesAudioPref,
                subtitleSettings: s.subtitleSettings,
                externalSubtitles: s.externalSubtitles,
                externalSubtitlesLoading: s.externalSubtitlesLoading,
                externalSubtitlesError: s.externalSubtitlesError,
                activeExternalSubtitleId: s.activeExternalSubtitleId,
                externalSubtitleApplyError: s.externalSubtitleApplyError,
              ),
            ),
          )
        : null;
    final KromaController? ctrl = tracksOverride == null
        ? ref.read(kromaControllerProvider.notifier)
        : null;

    final tracks = tracksOverride ?? dialogState?.availableTracks ?? const Tracks();
    final activeTrack =
        activeTrackOverride ?? dialogState?.activeTrack ?? const Track();
    final playingVod = dialogState?.playingVod;
    final isSeries = seriesNameOverride != null ||
        playingVod?.contentType == MediaContentType.series;
    final seriesName = seriesNameOverride ??
        (isSeries
            ? (playingVod?.seriesName ?? playingVod?.cleanTitle)
            : null);
    final savedPref =
        savedSeriesPrefOverride ?? dialogState?.activeSeriesAudioPref;
    final subtitleSettings = subtitleSettingsOverride ??
        dialogState?.subtitleSettings ??
        const SubtitleSettings();
    final isExternalPlayback = externalPlaybackOverride ??
        (playingVod != null &&
            playingVod.id == null &&
            playingVod.contentType == MediaContentType.movie);
    final externalSubtitles =
        externalSubtitlesOverride ?? dialogState?.externalSubtitles ?? const [];
    final externalSubtitlesLoading =
        externalSubtitlesLoadingOverride ??
        dialogState?.externalSubtitlesLoading ??
        false;
    final externalSubtitlesError =
        externalSubtitlesErrorOverride ?? dialogState?.externalSubtitlesError;
    final activeExternalSubtitleId = activeExternalSubtitleIdOverride ??
        dialogState?.activeExternalSubtitleId;
    final externalSubtitleApplyError = externalSubtitleApplyErrorOverride ??
        dialogState?.externalSubtitleApplyError;

    final audioTracks = VodTrackMatcher.realAudioTracks(tracks.audio);
    final subTracks = VodTrackMatcher.realSubtitleTracks(tracks.subtitle);
    final activePreset =
        savedPref?.preset ?? VodTrackMatcher.detectActivePreset(activeTrack);
    final subDisabled =
        activeTrack.subtitle.id == 'no' || activeTrack.subtitle.id.isEmpty;

    final screen = MediaQuery.sizeOf(context);
    final modalW = (screen.width - 40).clamp(320.0, 680.0);
    final modalH = (screen.height - 40).clamp(320.0, 640.0);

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

    Future<void> handleExternalSubtitle(StremioSubtitleSource source) async {
      if (onSelectExternalSubtitleOverride != null) {
        onSelectExternalSubtitleOverride!(source);
      } else {
        await ctrl?.setExternalSubtitle(source);
      }
    }

    Future<void> handleRetryExternalSubtitles() async {
      if (onRetryExternalSubtitlesOverride != null) {
        onRetryExternalSubtitlesOverride!();
      } else {
        await ctrl?.reloadExternalSubtitles();
      }
    }

    Future<void> handleSubtitleSettings(SubtitleSettings next) async {
      if (onChangeSubtitleSettingsOverride != null) {
        onChangeSubtitleSettingsOverride!(next);
      } else {
        await ctrl?.updateSubtitleSettings(next);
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
                                    if (isExternalPlayback) ...[
                                      const SizedBox(height: 10),
                                      const Text(
                                        'SUBTÍTULOS DE ADDONS',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 1.1,
                                          color: AppColors.inkMuted,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      if (externalSubtitlesLoading)
                                        const Padding(
                                          padding: EdgeInsets.symmetric(
                                            vertical: 8,
                                          ),
                                          child: Row(
                                            children: [
                                              SizedBox(
                                                width: 14,
                                                height: 14,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                  color: AppColors.inkMuted,
                                                ),
                                              ),
                                              SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  'Buscando subtítulos en addons...',
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    color: AppColors.inkMuted,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        )
                                      else if (externalSubtitlesError != null) ...[
                                        Text(
                                          externalSubtitlesError,
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            height: 1.35,
                                            color: AppColors.inkSecondary,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        _ManualTrackTile(
                                          label: 'Reintentar subtítulos',
                                          selected: false,
                                          onTap:
                                              handleRetryExternalSubtitles,
                                        ),
                                      ] else if (externalSubtitles.isEmpty)
                                        const Padding(
                                          padding: EdgeInsets.only(
                                            top: 4,
                                            left: 6,
                                          ),
                                          child: Text(
                                            'Sin subtítulos de addons para esta película',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: AppColors.inkMuted,
                                            ),
                                          ),
                                        )
                                      else
                                        for (final source
                                            in externalSubtitles)
                                          _ManualTrackTile(
                                            label: source.displayLabel,
                                            selected:
                                                activeExternalSubtitleId ==
                                                    source.id,
                                            onTap: () =>
                                                handleExternalSubtitle(source),
                                          ),
                                      if (externalSubtitleApplyError !=
                                          null) ...[
                                        const SizedBox(height: 4),
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(left: 6),
                                          child: Text(
                                            externalSubtitleApplyError,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              height: 1.35,
                                              color: AppColors.onAirRed,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 18),
                        const Divider(height: 1, color: AppColors.hairline),
                        const SizedBox(height: 14),

                        // Device-local Subtitle Size & Position controls (live)
                        const Text(
                          'SUBTÍTULOS (ESTE DISPOSITIVO)',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                            color: AppColors.inkMuted,
                          ),
                        ),
                        const SizedBox(height: 10),
                        _SubtitleOptionRow<SubtitleSize>(
                          label: 'Tamaño',
                          options: SubtitleSize.values,
                          selected: subtitleSettings.size,
                          labelOf: (v) => v.label,
                          onSelect: (size) => handleSubtitleSettings(
                            subtitleSettings.copyWith(size: size),
                          ),
                        ),
                        const SizedBox(height: 8),
                        _SubtitleOptionRow<SubtitlePosition>(
                          label: 'Posición',
                          options: SubtitlePosition.values,
                          selected: subtitleSettings.position,
                          labelOf: (v) => v.label,
                          onSelect: (position) => handleSubtitleSettings(
                            subtitleSettings.copyWith(position: position),
                          ),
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

class _SubtitleOptionRow<T> extends StatelessWidget {
  final String label;
  final List<T> options;
  final T selected;
  final String Function(T) labelOf;
  final ValueChanged<T> onSelect;

  const _SubtitleOptionRow({
    required this.label,
    required this.options,
    required this.selected,
    required this.labelOf,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 70,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.inkSecondary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FocusTraversalGroup(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final option in options)
                  _SubtitleChip(
                    label: labelOf(option),
                    selected: option == selected,
                    onTap: () => onSelect(option),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SubtitleChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SubtitleChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      onTap: onTap,
      builder: (context, highlighted, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: focused
              ? AppColors.surfaceLift
              : (selected
                  ? AppColors.signalAmber.withValues(alpha: 0.16)
                  : (highlighted
                      ? AppColors.ink.withValues(alpha: 0.05)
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
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: (selected || focused) ? FontWeight.w700 : FontWeight.w500,
            color: selected
                ? AppColors.signalAmber
                : (focused ? AppColors.ink : AppColors.inkSecondary),
          ),
        ),
      ),
    );
  }
}
