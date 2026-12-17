import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tv_focusable.dart';

/// Floating cinema-style action buttons shown during VOD series playback:
/// - "Saltar introducción" when playback is inside a verified intro interval.
/// - "Siguiente episodio" during credits/outro (or end fallback) when a next episode exists.
/// Fully navigable with TV D-Pad (Select/Enter to trigger, ↓ to open OSD) and mouse.
class VodSegmentActionOverlay extends StatelessWidget {
  final bool showSkipIntro;
  final bool showNextEpisode;
  final String? nextEpisodeCode;
  final String? nextEpisodeTitle;
  final bool osdVisible;
  final VoidCallback onSkipIntro;
  final VoidCallback onNextEpisode;
  final VoidCallback? onMoveDownToOsd;
  final FocusNode? skipIntroFocusNode;
  final FocusNode? nextEpisodeFocusNode;

  const VodSegmentActionOverlay({
    super.key,
    required this.showSkipIntro,
    required this.showNextEpisode,
    this.nextEpisodeCode,
    this.nextEpisodeTitle,
    required this.osdVisible,
    required this.onSkipIntro,
    required this.onNextEpisode,
    this.onMoveDownToOsd,
    this.skipIntroFocusNode,
    this.nextEpisodeFocusNode,
  });

  @override
  Widget build(BuildContext context) {
    if (!showSkipIntro && !showNextEpisode) {
      return const SizedBox.shrink();
    }

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      right: 28,
      bottom: osdVisible ? 156 : 36,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
              onMoveDownToOsd != null) {
            onMoveDownToOsd!();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (showSkipIntro)
              _SegmentActionPill(
                focusNode: skipIntroFocusNode,
                icon: Icons.fast_forward_rounded,
                label: 'Saltar introducción',
                primary: false,
                onTap: onSkipIntro,
              ),
            if (showSkipIntro && showNextEpisode) const SizedBox(height: 10),
            if (showNextEpisode)
              _SegmentActionPill(
                focusNode: nextEpisodeFocusNode,
                icon: Icons.skip_next_rounded,
                label: 'Siguiente episodio',
                subtitle: nextEpisodeCode,
                primary: true,
                onTap: onNextEpisode,
              ),
          ],
        ),
      ),
    );
  }
}

class _SegmentActionPill extends StatelessWidget {
  final FocusNode? focusNode;
  final IconData icon;
  final String label;
  final String? subtitle;
  final bool primary;
  final VoidCallback onTap;

  const _SegmentActionPill({
    this.focusNode,
    required this.icon,
    required this.label,
    this.subtitle,
    required this.primary,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      focusNode: focusNode,
      ensureVisibleOnFocus: false,
      onTap: onTap,
      builder: (context, highlighted, focused) {
        final bg = primary
            ? (focused ? Colors.white : AppColors.ink)
            : (focused
                ? AppColors.surfaceLift
                : AppColors.surface.withValues(alpha: 0.90));
        final fg = primary ? AppColors.canvas : AppColors.ink;
        final subFg = primary
            ? AppColors.canvas.withValues(alpha: 0.72)
            : AppColors.signalAmber;

        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: focused
                  ? AppColors.focusRing
                  : (primary
                      ? Colors.white.withValues(alpha: 0.25)
                      : Colors.white.withValues(alpha: highlighted ? 0.45 : 0.22)),
              width: focused ? 2.2 : 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: fg),
              const SizedBox(width: 9),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: subFg,
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
