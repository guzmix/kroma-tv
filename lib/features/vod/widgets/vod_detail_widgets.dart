import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/platform_capabilities.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/vod_item.dart';
import '../../../data/services/person_photo_resolver.dart';
import '../../mobile/mobile_theme.dart';
import '../vod_detail_logic.dart';

/// Shared cinematic tokens for TV/desktop vs mobile OLED detail views.
class VodDetailPalette {
  final Color canvas;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceLift;
  final Color ink;
  final Color inkSecondary;
  final Color inkMuted;
  final Color accent;
  final Color hairline;
  final Color hairlineStrong;
  final Color focusRing;
  final Color playingGreen;
  final Color onAirRed;
  final bool tvFocus;

  const VodDetailPalette({
    required this.canvas,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceLift,
    required this.ink,
    required this.inkSecondary,
    required this.inkMuted,
    required this.accent,
    required this.hairline,
    required this.hairlineStrong,
    required this.focusRing,
    required this.playingGreen,
    required this.onAirRed,
    required this.tvFocus,
  });

  static const tv = VodDetailPalette(
    canvas: AppColors.canvas,
    surface: AppColors.surface,
    surfaceElevated: AppColors.surfaceElevated,
    surfaceLift: AppColors.surfaceLift,
    ink: AppColors.ink,
    inkSecondary: AppColors.inkSecondary,
    inkMuted: AppColors.inkMuted,
    accent: AppColors.signalAmber,
    hairline: AppColors.hairline,
    hairlineStrong: AppColors.hairlineStrong,
    focusRing: AppColors.focusRing,
    playingGreen: AppColors.playingGreen,
    onAirRed: AppColors.onAirRed,
    tvFocus: true,
  );

  static const mobile = VodDetailPalette(
    canvas: MobileColors.canvas,
    surface: MobileColors.surface,
    surfaceElevated: MobileColors.surfaceRaised,
    surfaceLift: MobileColors.surfaceRaised,
    ink: MobileColors.ink,
    inkSecondary: MobileColors.inkSecondary,
    inkMuted: MobileColors.inkMuted,
    accent: MobileColors.accent,
    hairline: MobileColors.hairline,
    hairlineStrong: MobileColors.hairlineStrong,
    focusRing: MobileColors.ink,
    playingGreen: MobileColors.playingGreen,
    onAirRed: MobileColors.liveRed,
    tvFocus: false,
  );
}

class VodDetailArtwork extends StatelessWidget {
  final String? imageUrl;
  final String fallbackTitle;
  final BoxFit fit;
  final VodDetailPalette palette;
  final IconData fallbackIcon;
  final int? cacheWidth;

  const VodDetailArtwork({
    super.key,
    required this.imageUrl,
    required this.fallbackTitle,
    required this.palette,
    this.fit = BoxFit.cover,
    this.fallbackIcon = Icons.movie_rounded,
    this.cacheWidth,
  });

  @override
  Widget build(BuildContext context) {
    final url = imageUrl?.trim() ?? '';
    final isHero = cacheWidth == null;
    final resolvedCacheWidth = cacheWidth ??
        (PlatformCapabilities.isAndroidTv
            ? 1080
            : (PlatformCapabilities.isAndroid ? 1200 : 1600));
    final filterQuality = isHero
        ? FilterQuality.medium
        : (PlatformCapabilities.isAndroid
            ? FilterQuality.low
            : FilterQuality.medium);
    if (url.startsWith('file://')) {
      final file = File(url.substring(7));
      if (file.existsSync()) {
        return Image.file(
          file,
          fit: fit,
          width: double.infinity,
          height: double.infinity,
          cacheWidth: resolvedCacheWidth,
          filterQuality: filterQuality,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _fallback(),
        );
      }
    }
    if (url.startsWith('http')) {
      return CachedNetworkImage(
        imageUrl: url,
        fit: fit,
        width: double.infinity,
        height: double.infinity,
        memCacheWidth: resolvedCacheWidth,
        maxWidthDiskCache: isHero ? null : cacheWidth,
        filterQuality: filterQuality,
        fadeInDuration: PlatformCapabilities.isAndroid
            ? Duration.zero
            : const Duration(milliseconds: 140),
        fadeOutDuration: Duration.zero,
        errorWidget: (_, _, _) => _fallback(),
        placeholder: (_, _) => _fallback(),
      );
    }
    return _fallback();
  }

  Widget _fallback() {
    return ColoredBox(
      color: palette.surfaceElevated,
      child: Center(
        child: Icon(fallbackIcon, size: 28, color: palette.inkMuted),
      ),
    );
  }
}

class VodDetailHeroScrim extends StatelessWidget {
  final VodDetailPalette palette;
  final Color? ambientColor;
  final bool horizontalVignette;

  const VodDetailHeroScrim({
    super.key,
    required this.palette,
    this.ambientColor,
    this.horizontalVignette = false,
  });

  @override
  Widget build(BuildContext context) {
    final base = ambientColor ?? palette.canvas;
    final vertical = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.38, 0.76, 1.0],
          colors: [
            base.withValues(alpha: 0.16),
            base.withValues(alpha: 0.40),
            base.withValues(alpha: 0.88),
            base,
          ],
        ),
      ),
    );
    if (!horizontalVignette) return vertical;
    return Stack(
      fit: StackFit.expand,
      children: [
        vertical,
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              stops: const [0.0, 0.46, 0.78, 1.0],
              colors: [
                base.withValues(alpha: 0.74),
                base.withValues(alpha: 0.36),
                base.withValues(alpha: 0.08),
                Colors.transparent,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Adaptive Liquid Glass pill/circular surface.
///
/// Uses [BackdropFilter] blur on mobile and Windows, and omits [BackdropFilter]
/// completely on Android TV / Fire TV to preserve 60 fps D-pad fluidity.
class VodGlassSurface extends StatelessWidget {
  final Widget child;
  final VodDetailPalette palette;
  final Color? tintColor;
  final BorderRadius? borderRadius;
  final bool circular;
  final EdgeInsetsGeometry? padding;
  final double? width;
  final double? height;
  final bool focused;
  final bool highlighted;
  final bool active;
  final Color? activeColor;

  const VodGlassSurface({
    super.key,
    required this.child,
    required this.palette,
    this.tintColor,
    this.borderRadius,
    this.circular = false,
    this.padding,
    this.width,
    this.height,
    this.focused = false,
    this.highlighted = false,
    this.active = false,
    this.activeColor,
  });

  @override
  Widget build(BuildContext context) {
    final isTv = PlatformCapabilities.isAndroidTv;
    final resolvedRadius = circular
        ? BorderRadius.circular(AppRadii.pill)
        : (borderRadius ?? BorderRadius.circular(AppRadii.pill));
    final accent = activeColor ?? palette.accent;
    final baseTint = tintColor ?? palette.surfaceElevated;

    final Color fill;
    if (isTv) {
      fill = active
          ? Color.alphaBlend(
              accent.withValues(alpha: 0.22),
              baseTint.withValues(alpha: 0.82),
            )
          : Color.alphaBlend(
              palette.ink.withValues(
                alpha: (focused || highlighted) ? 0.14 : 0.08,
              ),
              baseTint.withValues(alpha: 0.78),
            );
    } else {
      fill = active
          ? Color.alphaBlend(
              accent.withValues(alpha: 0.22),
              baseTint.withValues(alpha: 0.48),
            )
          : Color.alphaBlend(
              palette.ink.withValues(
                alpha: (focused || highlighted) ? 0.14 : 0.08,
              ),
              baseTint.withValues(alpha: 0.44),
            );
    }

    final borderColor = focused
        ? palette.focusRing
        : (active
            ? accent.withValues(alpha: 0.56)
            : palette.ink.withValues(alpha: highlighted ? 0.22 : 0.18));

    final surface = AnimatedContainer(
      duration: AppMotion.duration(
        context,
        const Duration(milliseconds: 110),
      ),
      width: width,
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: resolvedRadius,
        border: Border.all(
          color: borderColor,
          width: focused ? 2.0 : 1.0,
        ),
      ),
      child: child,
    );

    if (isTv) {
      return ClipRRect(borderRadius: resolvedRadius, child: surface);
    }

    return ClipRRect(
      borderRadius: resolvedRadius,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: surface,
      ),
    );
  }
}

class VodDetailTitleMark extends StatelessWidget {
  final String title;
  final String? logoUrl;
  final VodDetailPalette palette;
  final double logoHeight;
  final double titleSize;
  final AlignmentGeometry alignment;
  final TextAlign textAlign;

  const VodDetailTitleMark({
    super.key,
    required this.title,
    required this.logoUrl,
    required this.palette,
    this.logoHeight = 72,
    this.titleSize = 32,
    this.alignment = Alignment.centerLeft,
    this.textAlign = TextAlign.start,
  });

  @override
  Widget build(BuildContext context) {
    final url = logoUrl?.trim() ?? '';
    if (url.startsWith('file://') || url.startsWith('http')) {
      return Align(
        alignment: alignment,
        child: SizedBox(
          height: logoHeight,
          child: _LogoOrTitle(
            url: url,
            title: title,
            palette: palette,
            titleSize: titleSize,
            alignment: alignment,
            textAlign: textAlign,
          ),
        ),
      );
    }
    return Align(
      alignment: alignment,
      child: _TitleText(
        title: title,
        palette: palette,
        titleSize: titleSize,
        textAlign: textAlign,
      ),
    );
  }
}

class _LogoOrTitle extends StatefulWidget {
  final String url;
  final String title;
  final VodDetailPalette palette;
  final double titleSize;
  final AlignmentGeometry alignment;
  final TextAlign textAlign;

  const _LogoOrTitle({
    required this.url,
    required this.title,
    required this.palette,
    required this.titleSize,
    required this.alignment,
    required this.textAlign,
  });

  @override
  State<_LogoOrTitle> createState() => _LogoOrTitleState();
}

class _LogoOrTitleState extends State<_LogoOrTitle> {
  bool _failed = false;

  @override
  Widget build(BuildContext context) {
    final resolvedAlignment =
        widget.alignment.resolve(Directionality.of(context));
    if (_failed) {
      return _TitleText(
        title: widget.title,
        palette: widget.palette,
        titleSize: widget.titleSize,
        textAlign: widget.textAlign,
      );
    }
    if (widget.url.startsWith('file://')) {
      final file = File(widget.url.substring(7));
      if (!file.existsSync()) {
        return _TitleText(
          title: widget.title,
          palette: widget.palette,
          titleSize: widget.titleSize,
          textAlign: widget.textAlign,
        );
      }
      return Image.file(
        file,
        fit: BoxFit.contain,
        alignment: resolvedAlignment,
        cacheHeight: 180,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _failed = true);
          });
          return _TitleText(
            title: widget.title,
            palette: widget.palette,
            titleSize: widget.titleSize,
            textAlign: widget.textAlign,
          );
        },
      );
    }
    return CachedNetworkImage(
      imageUrl: widget.url,
      fit: BoxFit.contain,
      alignment: resolvedAlignment,
      memCacheHeight: 180,
      maxHeightDiskCache: 220,
      fadeInDuration: PlatformCapabilities.isAndroid
          ? Duration.zero
          : const Duration(milliseconds: 120),
      fadeOutDuration: Duration.zero,
      errorWidget: (_, _, _) => _TitleText(
        title: widget.title,
        palette: widget.palette,
        titleSize: widget.titleSize,
        textAlign: widget.textAlign,
      ),
      placeholder: (_, _) => _TitleText(
        title: widget.title,
        palette: widget.palette,
        titleSize: widget.titleSize,
        textAlign: widget.textAlign,
      ),
    );
  }
}

class _TitleText extends StatelessWidget {
  final String title;
  final VodDetailPalette palette;
  final double titleSize;
  final TextAlign textAlign;

  const _TitleText({
    required this.title,
    required this.palette,
    required this.titleSize,
    required this.textAlign,
  });

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: textAlign,
      style: TextStyle(
        fontFamily: AppFonts.display,
        fontSize: titleSize,
        fontWeight: FontWeight.w700,
        height: 1.05,
        color: palette.ink,
      ),
    );
  }
}

class VodDetailMetaRow extends StatelessWidget {
  final List<String> items;
  final VodDetailPalette palette;
  final WrapAlignment alignment;

  const VodDetailMetaRow({
    super.key,
    required this.items,
    required this.palette,
    this.alignment = WrapAlignment.start,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Wrap(
      alignment: alignment,
      spacing: 10,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0)
            Text(
              '·',
              style: TextStyle(fontSize: 12, color: palette.inkMuted),
            ),
          Text(
            items[i],
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 13,
              fontWeight: FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: palette.inkSecondary,
            ),
          ),
        ],
      ],
    );
  }
}

/// Clean secondary genre line placed directly under [VodDetailMetaRow].
class VodDetailGenresLine extends StatelessWidget {
  final String? genres;
  final VodDetailPalette palette;
  final TextAlign textAlign;

  const VodDetailGenresLine({
    super.key,
    required this.genres,
    required this.palette,
    this.textAlign = TextAlign.start,
  });

  @override
  Widget build(BuildContext context) {
    final text = genres?.trim() ?? '';
    if (text.isEmpty) return const SizedBox.shrink();
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: textAlign,
      style: TextStyle(
        fontFamily: AppFonts.sans,
        fontSize: 12.5,
        fontWeight: FontWeight.w400,
        color: palette.inkMuted,
      ),
    );
  }
}

class VodExpandableSynopsis extends StatefulWidget {
  final String text;
  final VodDetailPalette palette;
  final int collapsedLines;

  const VodExpandableSynopsis({
    super.key,
    required this.text,
    required this.palette,
    this.collapsedLines = 3,
  });

  @override
  State<VodExpandableSynopsis> createState() => _VodExpandableSynopsisState();
}

class _VodExpandableSynopsisState extends State<VodExpandableSynopsis> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final text = widget.text.trim();
    if (text.isEmpty) return const SizedBox.shrink();
    final canExpand = text.length > 140;

    Widget body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          text,
          maxLines: _expanded ? 20 : widget.collapsedLines,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 14,
            height: 1.45,
            color: widget.palette.inkSecondary,
          ),
        ),
        if (canExpand) ...[
          const SizedBox(height: 6),
          Text(
            _expanded ? 'Mostrar menos' : 'Leer más',
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: widget.palette.ink,
            ),
          ),
        ],
      ],
    );

    void toggle() {
      if (!canExpand) return;
      setState(() => _expanded = !_expanded);
    }

    if (widget.palette.tvFocus) {
      return TvFocusable(
        onTap: toggle,
        builder: (context, highlighted, focused) => AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 110),
          ),
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.sm),
            border: Border.all(
              color: focused ? widget.palette.focusRing : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: body,
        ),
      );
    }

    return GestureDetector(
      onTap: toggle,
      behavior: HitTestBehavior.opaque,
      child: body,
    );
  }
}

class VodDetailActionButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final VodDetailPalette palette;
  final bool primary;
  final bool active;
  final bool autofocus;
  final bool ensureVisibleOnFocus;
  final VoidCallback? onFocused;
  final FocusNode? focusNode;
  final Color? activeColor;
  final Color? ambientColor;

  const VodDetailActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.palette,
    this.onTap,
    this.primary = false,
    this.active = false,
    this.autofocus = false,
    this.ensureVisibleOnFocus = true,
    this.onFocused,
    this.focusNode,
    this.activeColor,
    this.ambientColor,
  });

  @override
  Widget build(BuildContext context) {
    final accent = activeColor ?? palette.accent;

    Widget buildFace(bool highlighted, bool focused) {
      final fg = primary ? palette.canvas : (active ? accent : palette.ink);
      final content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: primary ? 21 : 17, color: fg),
          const SizedBox(width: 7),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: primary ? 14 : 13,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      );

      if (primary) {
        return AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 110),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
          decoration: BoxDecoration(
            color: palette.ink,
            borderRadius: BorderRadius.circular(AppRadii.pill),
            border: Border.all(
              color: focused ? palette.accent : Colors.transparent,
              width: focused ? 2.0 : 1.0,
            ),
          ),
          child: content,
        );
      }

      return VodGlassSurface(
        palette: palette,
        tintColor: ambientColor,
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
        focused: focused,
        highlighted: highlighted,
        active: active,
        activeColor: accent,
        child: content,
      );
    }

    if (palette.tvFocus) {
      final button = TvFocusable(
        autofocus: autofocus,
        focusNode: focusNode,
        ensureVisibleOnFocus: ensureVisibleOnFocus,
        onTap: onTap,
        builder: (context, highlighted, focused) =>
            buildFace(highlighted, focused),
      );
      if (onFocused == null) return button;
      return Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) {
          if (focused) onFocused!();
        },
        child: button,
      );
    }

    return GestureDetector(
      onTap: onTap,
      child: buildFace(false, false),
    );
  }
}

class VodSeasonTabs extends StatelessWidget {
  final List<int> seasons;
  final int selectedSeason;
  final List<VodItem> episodes;
  final VodDetailPalette palette;
  final ValueChanged<int> onSelectSeason;
  final void Function(int season, List<VodItem> seasonEps)? onSeasonMenu;

  const VodSeasonTabs({
    super.key,
    required this.seasons,
    required this.selectedSeason,
    required this.episodes,
    required this.palette,
    required this.onSelectSeason,
    this.onSeasonMenu,
  });

  @override
  Widget build(BuildContext context) {
    final bySeason = <int, List<VodItem>>{};
    for (final ep in episodes) {
      (bySeason[ep.effectiveSeasonNumber] ??= <VodItem>[]).add(ep);
    }
    return SizedBox(
      height: 44,
      child: FocusTraversalGroup(
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          itemCount: seasons.length,
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (_, idx) {
            final season = seasons[idx];
            final active = season == selectedSeason;
            final tabEpisodes = bySeason[season] ?? const <VodItem>[];
            final fullyWatched = tabEpisodes.isNotEmpty &&
                tabEpisodes.every((e) => e.isWatched);

            Widget tab(bool highlighted, bool focused) {
              return Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: focused
                          ? palette.surfaceLift
                          : (highlighted
                              ? palette.ink.withValues(alpha: 0.05)
                              : Colors.transparent),
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      border: Border.all(
                        color: focused ? palette.focusRing : Colors.transparent,
                        width: 1.5,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Temporada $season',
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 13,
                            fontWeight: (focused || active)
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: (focused || active || highlighted)
                                ? palette.ink
                                : palette.inkMuted,
                          ),
                        ),
                        if (fullyWatched) ...[
                          const SizedBox(width: 5),
                          Icon(
                            Icons.check_circle_rounded,
                            size: 13,
                            color: palette.playingGreen,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (active)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 0,
                      child: Container(height: 2, color: palette.ink),
                    ),
                ],
              );
            }

            if (!palette.tvFocus) {
              return GestureDetector(
                onTap: () => onSelectSeason(season),
                onLongPress: onSeasonMenu == null
                    ? null
                    : () => onSeasonMenu!(season, tabEpisodes),
                child: tab(false, false),
              );
            }

            return Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onFocusChange: (focused) {
                if (focused) onSelectSeason(season);
              },
              child: TvFocusable(
                onTap: () => onSelectSeason(season),
                onLongPress: onSeasonMenu == null
                    ? null
                    : () => onSeasonMenu!(season, tabEpisodes),
                onSecondaryTap: onSeasonMenu == null
                    ? null
                    : () => onSeasonMenu!(season, tabEpisodes),
                builder: (context, highlighted, focused) =>
                    tab(highlighted, focused),
              ),
            );
          },
        ),
      ),
    );
  }
}

class VodEpisodeCard extends StatelessWidget {
  final VodItem episode;
  final String? fallbackArtUrl;
  final VodDetailPalette palette;
  final bool antiSpoiler;
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback onPlay;
  final VoidCallback onToggleWatched;
  final VoidCallback? onWatchedMenu;

  const VodEpisodeCard({
    super.key,
    required this.episode,
    required this.palette,
    required this.antiSpoiler,
    required this.onPlay,
    required this.onToggleWatched,
    this.fallbackArtUrl,
    this.autofocus = false,
    this.focusNode,
    this.onWatchedMenu,
  });

  @override
  Widget build(BuildContext context) {
    final hideSpoilers = VodDetailLogic.hideEpisodeSpoilers(
      episode,
      antiSpoiler,
    );
    final cleanTitle = VodDetailLogic.cleanEpisodeTitle(episode);
    final durationLabel = VodDetailLogic.episodeDurationLabel(episode);
    final rawPlot = episode.plot?.trim() ?? '';
    final synopsis = hideSpoilers ? 'Sinopsis oculta' : rawPlot;
    final cardWidth = palette.tvFocus ? 252.0 : 224.0;
    final progressValue =
        episode.isWatched ? 1.0 : episode.watchProgress.clamp(0.0, 1.0);

    Widget card(bool highlighted, bool focused) {
      final emphasized = episode.hasResume || focused;
      final borderRadius = BorderRadius.circular(AppRadii.lg);
      return RepaintBoundary(
        child: AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 110),
          ),
          width: cardWidth,
          height: double.infinity,
          decoration: BoxDecoration(
            color: emphasized
                ? null
                : (highlighted ? palette.surfaceLift : palette.surface),
            gradient: emphasized
                ? const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      AppColors.episodeCardActiveA,
                      AppColors.episodeCardActiveB,
                    ],
                  )
                : null,
            borderRadius: borderRadius,
            border: Border.all(
              color: focused
                  ? palette.focusRing
                  : (episode.hasResume
                      ? palette.accent.withValues(alpha: 0.55)
                      : palette.hairlineStrong),
              width: focused ? 2 : 1,
            ),
          ),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: emphasized
                          ? palette.accent.withValues(alpha: 0.18)
                          : palette.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                    ),
                    child: Text(
                      episode.episodeCode,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color:
                            emphasized ? palette.accent : palette.inkSecondary,
                      ),
                    ),
                  ),
                  if (durationLabel != null) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        durationLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 11.5,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: palette.inkMuted,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (episode.isWatched)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: palette.playingGreen.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                        border: Border.all(
                          color: palette.playingGreen.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_rounded,
                            size: 12,
                            color: palette.playingGreen,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            'Visto',
                            style: TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: palette.playingGreen,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: emphasized
                            ? palette.accent
                            : palette.surfaceElevated,
                        border: emphasized
                            ? null
                            : Border.all(color: palette.hairlineStrong),
                      ),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 15,
                        color: emphasized ? palette.canvas : palette.ink,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                cleanTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: palette.ink,
                ),
              ),
              const SizedBox(height: 4),
              Expanded(
                child: synopsis.isEmpty
                    ? const SizedBox.shrink()
                    : Text(
                        synopsis,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 12,
                          height: 1.3,
                          fontStyle: hideSpoilers
                              ? FontStyle.italic
                              : FontStyle.normal,
                          color: hideSpoilers
                              ? palette.inkMuted
                              : palette.inkSecondary,
                        ),
                      ),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                child: LinearProgressIndicator(
                  value: progressValue,
                  minHeight: 3,
                  backgroundColor: palette.ink.withValues(alpha: 0.10),
                  valueColor: AlwaysStoppedAnimation<Color>(
                    episode.isWatched ? palette.playingGreen : palette.accent,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (!palette.tvFocus) {
      return GestureDetector(
        onTap: onPlay,
        onLongPress: onWatchedMenu ?? onToggleWatched,
        child: card(false, false),
      );
    }

    return TvFocusable(
      autofocus: autofocus,
      focusNode: focusNode,
      onTap: onPlay,
      onLongPress: onWatchedMenu ?? onToggleWatched,
      onSecondaryTap: onWatchedMenu ?? onToggleWatched,
      builder: (context, highlighted, focused) => card(highlighted, focused),
    );
  }
}

class VodCastRail extends StatefulWidget {
  final List<String> directors;
  final List<String> cast;
  final VodDetailPalette palette;
  final ValueChanged<String> onSelectPerson;
  final PersonPhotoResolver? photoResolver;
  final String? mediaKey;
  final String? imdbId;
  final String? seriesTitle;

  const VodCastRail({
    super.key,
    required this.directors,
    required this.cast,
    required this.palette,
    required this.onSelectPerson,
    this.photoResolver,
    this.mediaKey,
    this.imdbId,
    this.seriesTitle,
  });

  @override
  State<VodCastRail> createState() => _VodCastRailState();
}

class _VodCastRailState extends State<VodCastRail> {
  Map<String, String> _characters = const {};

  PersonPhotoResolver get _resolver =>
      widget.photoResolver ?? PersonPhotoResolver.instance;

  @override
  void initState() {
    super.initState();
    _seedAndResolveCharacters();
  }

  @override
  void didUpdateWidget(covariant VodCastRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaKey != widget.mediaKey ||
        oldWidget.imdbId != widget.imdbId ||
        oldWidget.seriesTitle != widget.seriesTitle ||
        oldWidget.photoResolver != widget.photoResolver) {
      _seedAndResolveCharacters();
    }
  }

  void _seedAndResolveCharacters() {
    final key = widget.mediaKey?.trim() ?? '';
    if (key.isEmpty) {
      _characters = const {};
      return;
    }
    final seeded = <String, String>{};
    for (final actor in widget.cast.take(12)) {
      final hit = _resolver.cachedCharacter(key, actor) ??
          ((widget.seriesTitle?.trim().isNotEmpty ?? false)
              ? _resolver.cachedCharacter(widget.seriesTitle!, actor)
              : null);
      if (hit != null && hit.isNotEmpty) {
        seeded[PersonPhotoResolver.cacheKey(actor)] = hit;
      }
    }
    _characters = seeded;

    final hasImdb = (widget.imdbId?.trim().isNotEmpty ?? false);
    final hasSeries = (widget.seriesTitle?.trim().isNotEmpty ?? false);
    if (hasImdb || hasSeries) {
      unawaited(_loadCharacters(key));
    }
  }

  Future<void> _loadCharacters(String key) async {
    final resolved = await _resolver.resolveWorkCharacters(
      mediaKey: key,
      imdbId: widget.imdbId,
      seriesTitle: widget.seriesTitle,
    );
    if (!mounted || (widget.mediaKey?.trim() ?? '') != key) return;
    if (resolved.isNotEmpty) {
      setState(() => _characters = resolved);
    }
  }

  String? _characterFor(String actorName) {
    final pKey = PersonPhotoResolver.cacheKey(actorName);
    final fromState = _characters[pKey];
    if (fromState != null && fromState.isNotEmpty) return fromState;
    final mKey = widget.mediaKey?.trim() ?? '';
    if (mKey.isNotEmpty) {
      final cached = _resolver.cachedCharacter(mKey, actorName);
      if (cached != null && cached.isNotEmpty) return cached;
    }
    final series = widget.seriesTitle?.trim() ?? '';
    if (series.isNotEmpty) {
      final cached = _resolver.cachedCharacter(series, actorName);
      if (cached != null && cached.isNotEmpty) return cached;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final people = <({String name, bool isDirector})>[
      for (final d in widget.directors.take(4)) (name: d, isDirector: true),
      for (final c in widget.cast.take(12)) (name: c, isDirector: false),
    ];
    if (people.isEmpty) return const SizedBox.shrink();

    final palette = widget.palette;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.0);
    final railHeight = (74 + 54 * textScale).ceilToDouble();
    return Column(
      key: const ValueKey('vod_cast_rail'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
          child: Text(
            'Reparto y equipo',
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: palette.ink,
            ),
          ),
        ),
        SizedBox(
          height: railHeight,
          child: FocusTraversalGroup(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              itemCount: people.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, idx) {
                final person = people[idx];
                final subtitle = person.isDirector
                    ? 'Dirección'
                    : _characterFor(person.name);

                Widget item(bool highlighted, bool focused) {
                  return SizedBox(
                    width: 94,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [
                        VodPersonAvatar(
                          name: person.name,
                          palette: palette,
                          resolver: widget.photoResolver,
                          radius: 29,
                          isDirector: person.isDirector,
                          focused: focused,
                          highlighted: highlighted,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          person.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 12,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                            color: focused ? palette.focusRing : palette.ink,
                          ),
                        ),
                        if (subtitle != null && subtitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 11,
                              fontWeight: person.isDirector
                                  ? FontWeight.w500
                                  : FontWeight.w400,
                              color: person.isDirector
                                  ? palette.accent.withValues(alpha: 0.9)
                                  : palette.inkMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                }

                if (!palette.tvFocus) {
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onSelectPerson(person.name),
                    child: item(false, false),
                  );
                }
                return TvFocusable(
                  onTap: () => widget.onSelectPerson(person.name),
                  builder: (context, highlighted, focused) =>
                      item(highlighted, focused),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

final RegExp _vodPersonWhitespaceRegex = RegExp(r'\s+');

String vodPersonInitials(String name) {
  final parts = name
      .trim()
      .split(_vodPersonWhitespaceRegex)
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) {
    return parts.first.substring(0, 1).toUpperCase();
  }
  return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
}

/// Circular cast/crew avatar that resolves a headshot lazily and falls back
/// to initials over a calibrated diagonal gradient when no photo exists.
class VodPersonAvatar extends StatefulWidget {
  final String name;
  final VodDetailPalette palette;
  final PersonPhotoResolver? resolver;
  final double radius;
  final bool isDirector;
  final bool focused;
  final bool highlighted;

  const VodPersonAvatar({
    super.key,
    required this.name,
    required this.palette,
    this.resolver,
    this.radius = 29,
    this.isDirector = false,
    this.focused = false,
    this.highlighted = false,
  });

  @override
  State<VodPersonAvatar> createState() => _VodPersonAvatarState();
}

class _VodPersonAvatarState extends State<VodPersonAvatar> {
  String? _url;
  bool _imageFailed = false;

  PersonPhotoResolver get _resolver =>
      widget.resolver ?? PersonPhotoResolver.instance;

  @override
  void initState() {
    super.initState();
    _url = _resolver.cachedUrl(widget.name);
    unawaited(_resolve());
  }

  @override
  void didUpdateWidget(covariant VodPersonAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.name != widget.name || oldWidget.resolver != widget.resolver) {
      _imageFailed = false;
      _url = _resolver.cachedUrl(widget.name);
      unawaited(_resolve());
    }
  }

  Future<void> _resolve() async {
    final requested = widget.name;
    final url = await _resolver.resolve(requested);
    if (!mounted || widget.name != requested) return;
    if (url != _url) {
      setState(() => _url = url);
    }
  }

  @override
  Widget build(BuildContext context) {
    final diameter = widget.radius * 2;
    final initials = vodPersonInitials(widget.name);
    final ringColor = widget.focused
        ? widget.palette.focusRing
        : (widget.isDirector
            ? widget.palette.accent
                .withValues(alpha: widget.highlighted ? 0.85 : 0.45)
            : (widget.highlighted
                ? widget.palette.ink.withValues(alpha: 0.45)
                : widget.palette.hairlineStrong));
    final ringWidth = widget.focused ? 2.0 : (widget.isDirector ? 1.4 : 1.0);

    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: widget.isDirector
              ? const [AppColors.avatarDirectorA, AppColors.avatarDirectorB]
              : const [AppColors.avatarActorA, AppColors.avatarActorB],
        ),
      ),
      child: Center(
        child: Text(
          initials,
          style: TextStyle(
            fontFamily: AppFonts.display,
            fontSize: widget.radius >= 26 ? 19 : 14,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: widget.isDirector
                ? widget.palette.accent
                : widget.palette.ink,
          ),
        ),
      ),
    );

    final url = _url?.trim() ?? '';
    Widget inner;
    if (_imageFailed || url.isEmpty || !_isAllowedPhotoUrl(url)) {
      inner = fallback;
    } else {
      final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
      final cacheWidth = PlatformCapabilities.isAndroidTv
          ? (diameter * dpr).round().clamp(180, 280)
          : (diameter * dpr).round().clamp(220, 360);
      if (url.startsWith('file://')) {
        final file = File(url.substring(7));
        if (!file.existsSync()) {
          inner = fallback;
        } else {
          inner = Image.file(
            file,
            fit: BoxFit.cover,
            alignment: const Alignment(0, -0.35),
            width: diameter,
            height: diameter,
            cacheWidth: cacheWidth,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) setState(() => _imageFailed = true);
              });
              return fallback;
            },
          );
        }
      } else {
        inner = CachedNetworkImage(
          imageUrl: url,
          fit: BoxFit.cover,
          alignment: const Alignment(0, -0.35),
          width: diameter,
          height: diameter,
          memCacheWidth: cacheWidth,
          filterQuality: FilterQuality.medium,
          fadeInDuration: PlatformCapabilities.isAndroid
              ? Duration.zero
              : const Duration(milliseconds: 100),
          fadeOutDuration: Duration.zero,
          placeholder: (_, _) => fallback,
          errorWidget: (_, _, _) => fallback,
        );
      }
    }

    return Container(
      width: diameter,
      height: diameter,
      decoration: const BoxDecoration(shape: BoxShape.circle),
      foregroundDecoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: ringColor, width: ringWidth),
      ),
      clipBehavior: Clip.antiAlias,
      child: inner,
    );
  }
}

bool _isAllowedPhotoUrl(String url) {
  if (url.startsWith('file://')) return true;
  final uri = Uri.tryParse(url);
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}

class VodSimilarRail extends StatelessWidget {
  final String title;
  final int itemCount;
  final VodDetailPalette palette;
  final Widget Function(BuildContext context, int index) itemBuilder;

  const VodSimilarRail({
    super.key,
    required this.title,
    required this.itemCount,
    required this.palette,
    required this.itemBuilder,
  });

  @override
  Widget build(BuildContext context) {
    if (itemCount <= 0) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('vod_similar_rail'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
          child: Text(
            title,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: palette.ink,
            ),
          ),
        ),
        SizedBox(
          height: 168,
          child: FocusTraversalGroup(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              itemCount: itemCount,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: itemBuilder,
            ),
          ),
        ),
      ],
    );
  }
}

class VodSimilarPoster extends StatelessWidget {
  final String title;
  final String? posterUrl;
  final VodDetailPalette palette;
  final VoidCallback onTap;

  const VodSimilarPoster({
    super.key,
    required this.title,
    required this.posterUrl,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    Widget poster(bool highlighted, bool focused) {
      return RepaintBoundary(
        child: SizedBox(
          width: 96,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: AnimatedContainer(
                  duration: AppMotion.duration(
                    context,
                    const Duration(milliseconds: 110),
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    border: Border.all(
                      color: focused ? palette.focusRing : palette.hairline,
                      width: focused ? 2 : 1,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: VodDetailArtwork(
                    imageUrl: posterUrl,
                    fallbackTitle: title,
                    palette: palette,
                    cacheWidth: PlatformCapabilities.isAndroid ? 200 : 280,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: palette.ink,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (!palette.tvFocus) {
      return GestureDetector(onTap: onTap, child: poster(false, false));
    }
    return TvFocusable(
      onTap: onTap,
      builder: (context, highlighted, focused) => poster(highlighted, focused),
    );
  }
}

class VodTechnicalFooter extends StatelessWidget {
  final List<String> items;
  final VodDetailPalette palette;

  const VodTechnicalFooter({
    super.key,
    required this.items,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('vod_technical_footer'),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Información técnica',
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: palette.inkMuted,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            items.join('  ·  '),
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 12,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: palette.inkSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class VodDetailBackButton extends StatelessWidget {
  final VodDetailPalette palette;
  final VoidCallback onBack;
  final Color? ambientColor;

  const VodDetailBackButton({
    super.key,
    required this.palette,
    required this.onBack,
    this.ambientColor,
  });

  @override
  Widget build(BuildContext context) {
    Widget face(bool highlighted, bool focused) {
      return VodGlassSurface(
        palette: palette,
        tintColor: ambientColor,
        circular: true,
        width: 40,
        height: 40,
        focused: focused,
        highlighted: highlighted,
        child: Center(
          child: Icon(Icons.arrow_back_rounded, size: 20, color: palette.ink),
        ),
      );
    }

    if (!palette.tvFocus) {
      return GestureDetector(
        onTap: onBack,
        behavior: HitTestBehavior.opaque,
        child: face(false, false),
      );
    }
    return TvFocusable(
      onTap: onBack,
      builder: (context, highlighted, focused) => face(highlighted, focused),
    );
  }
}

/// Full-screen TV/desktop shell that dismisses on Escape / Back.
class VodDetailFullscreenScaffold extends StatelessWidget {
  final Widget child;
  final Color canvas;

  const VodDetailFullscreenScaffold({
    super.key,
    required this.child,
    required this.canvas,
  });

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
        SingleActivator(LogicalKeyboardKey.goBack): DismissIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              Navigator.of(context).maybePop();
              return null;
            },
          ),
        },
        child: Material(
          color: canvas,
          child: SizedBox.expand(child: child),
        ),
      ),
    );
  }
}
