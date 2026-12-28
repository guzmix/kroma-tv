import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/sport_news_item.dart';
import '../../mobile/mobile_theme.dart';
import 'sports_visual_widgets.dart';

/// DAZN-inspired full-width editorial news cover banner displayed above the
/// sports schedule. Showcases visually rich daily sports headlines with high-res
/// photography, left/right navigation arrows, and pill+dot pagination.
class SportsNewsHeroBanner extends StatefulWidget {
  final List<SportNewsItem> items;
  final bool isMobile;
  final FocusNode? focusNode;
  final VoidCallback? onFocusHeader;
  final VoidCallback? onMoveDown;

  const SportsNewsHeroBanner({
    super.key,
    required this.items,
    this.isMobile = false,
    this.focusNode,
    this.onFocusHeader,
    this.onMoveDown,
  });

  @override
  State<SportsNewsHeroBanner> createState() => _SportsNewsHeroBannerState();
}

class _SportsNewsHeroBannerState extends State<SportsNewsHeroBanner> {
  static const Duration _autoAdvanceInterval = Duration(seconds: 8);

  FocusNode? _ownedFocusNode;
  int _activeIndex = 0;
  bool _focused = false;
  Timer? _autoTimer;

  FocusNode get _effectiveFocusNode =>
      widget.focusNode ??
      (_ownedFocusNode ??= FocusNode(debugLabel: 'SportsNewsHeroBanner'));

  @override
  void initState() {
    super.initState();
    _scheduleAutoAdvance();
  }

  @override
  void didUpdateWidget(covariant SportsNewsHeroBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.items.isEmpty) {
      _activeIndex = 0;
      _autoTimer?.cancel();
      return;
    }
    if (_activeIndex >= widget.items.length) {
      _activeIndex = 0;
    }
    if (oldWidget.items.length != widget.items.length ||
        (oldWidget.items.isNotEmpty &&
            widget.items.isNotEmpty &&
            oldWidget.items.first.id != widget.items.first.id)) {
      _activeIndex = 0;
      _scheduleAutoAdvance();
    }
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _ownedFocusNode?.dispose();
    super.dispose();
  }

  void _scheduleAutoAdvance() {
    _autoTimer?.cancel();
    if (widget.items.length <= 1) return;
    _autoTimer = Timer.periodic(_autoAdvanceInterval, (_) {
      if (!mounted || _focused || widget.items.length <= 1) return;
      if (MediaQuery.disableAnimationsOf(context)) return;
      setState(() {
        _activeIndex = (_activeIndex + 1) % widget.items.length;
      });
    });
  }

  void _step(int delta) {
    if (widget.items.length <= 1) return;
    setState(() {
      _activeIndex =
          (_activeIndex + delta + widget.items.length) % widget.items.length;
    });
    _scheduleAutoAdvance();
  }

  void _jumpTo(int index) {
    if (index < 0 || index >= widget.items.length || index == _activeIndex) {
      return;
    }
    setState(() => _activeIndex = index);
    _scheduleAutoAdvance();
  }

  String? _formatRelativeAge(DateTime? publishedUtc) {
    if (publishedUtc == null) return null;
    final diff = DateTime.now().toUtc().difference(publishedUtc);
    if (diff.isNegative || diff.inMinutes < 5) return 'Ahora';
    if (diff.inMinutes < 60) return 'Hace ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'Hace ${diff.inHours}h';
    if (diff.inDays == 1) return 'Ayer';
    if (diff.inDays < 7) return 'Hace ${diff.inDays} días';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();

    final item = widget.items[_activeIndex.clamp(0, widget.items.length - 1)];
    final canvas = widget.isMobile ? MobileColors.canvas : AppColors.canvas;
    final surface =
        widget.isMobile ? MobileColors.surface : AppColors.surfaceElevated;
    final hairlineStrong =
        widget.isMobile ? MobileColors.hairlineStrong : AppColors.hairlineStrong;
    final accent = resolveCompetitionAccentColor(item.categoryLabel, item.sport);
    final ageLabel = _formatRelativeAge(item.publishedAtUtc);
    final bannerHeight = widget.isMobile ? 224.0 : 300.0;
    final animDuration = AppMotion.duration(
      context,
      const Duration(milliseconds: 360),
    );

    final bannerCard = AnimatedScale(
      scale: (!widget.isMobile && _focused) ? 1.008 : 1.0,
      duration: AppMotion.duration(
        context,
        const Duration(milliseconds: 120),
      ),
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        key: const Key('sports_news_hero_banner_frame'),
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 120),
        ),
        height: bannerHeight,
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(AppRadii.xl),
          boxShadow: (!widget.isMobile && _focused)
              ? [
                  BoxShadow(
                    color: AppColors.focusRing.withValues(alpha: 0.34),
                    blurRadius: 16,
                    spreadRadius: 0.5,
                  ),
                ]
              : null,
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.xl),
          border: Border.all(
            color: (!widget.isMobile && _focused)
                ? AppColors.focusRing
                : hairlineStrong,
            width: (!widget.isMobile && _focused) ? 2.5 : 1.0,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.xl),
          child: Stack(
          fit: StackFit.expand,
          children: [
            // ── Full-bleed editorial cover photo with smooth crossfade ────────
            AnimatedSwitcher(
              duration: animDuration,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: SizedBox.expand(
                key: ValueKey<String>(item.id),
                child: CachedNetworkImage(
                  imageUrl: item.imageUrl,
                  fit: BoxFit.cover,
                  alignment: const Alignment(0.0, -0.22),
                  memCacheWidth: widget.isMobile ? 960 : 1440,
                  fadeInDuration: AppMotion.duration(
                    context,
                    const Duration(milliseconds: 220),
                  ),
                  placeholder: (_, _) => DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color.lerp(surface, accent, 0.30)!,
                          canvas,
                        ],
                      ),
                    ),
                  ),
                  errorWidget: (_, _, _) => DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color.lerp(surface, accent, 0.34)!,
                          canvas,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // ── Directional cinema scrim (left + bottom) for WCAG readability ─
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      stops: const [0.0, 0.42, 0.72, 1.0],
                      colors: [
                        canvas.withValues(alpha: 0.94),
                        canvas.withValues(alpha: 0.76),
                        canvas.withValues(alpha: 0.28),
                        Colors.black.withValues(alpha: 0.10),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      stops: const [0.0, 0.36, 0.75, 1.0],
                      colors: [
                        canvas.withValues(alpha: 0.90),
                        canvas.withValues(alpha: 0.34),
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.14),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // ── Editorial copy block anchored bottom-left (DAZN hero layout) ──
            Positioned(
              left: widget.isMobile ? 16 : 56,
              right: widget.isMobile ? 16 : 56,
              bottom: widget.isMobile ? 16 : 26,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: widget.isMobile ? double.infinity : 640,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Source & competition eyebrow
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            [
                              'ACTUALIDAD',
                              item.categoryLabel.toUpperCase(),
                              item.sourceName.toUpperCase(),
                              ?ageLabel,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.7,
                              color: AppColors.ink.withValues(alpha: 0.84),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // Bold editorial headline
                    AnimatedSwitcher(
                      duration: animDuration,
                      child: SizedBox(
                        key: ValueKey<String>('hl_${item.id}'),
                        width: double.infinity,
                        child: Text(
                          item.headline,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: widget.isMobile ? 19 : 27,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: Colors.white,
                            height: 1.15,
                            shadows: const [
                              Shadow(color: Colors.black54, blurRadius: 10),
                            ],
                          ),
                        ),
                      ),
                    ),

                    if (item.description != null &&
                        item.description!.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        item.description!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: widget.isMobile ? 12 : 14,
                          fontWeight: FontWeight.w400,
                          color: AppColors.ink.withValues(alpha: 0.80),
                          height: 1.35,
                        ),
                      ),
                    ],

                    // DAZN-style pill + dots pagination indicator
                    if (widget.items.length > 1) ...[
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          for (var i = 0; i < widget.items.length; i++) ...[
                            if (i > 0) const SizedBox(width: 6),
                            GestureDetector(
                              onTap: () => _jumpTo(i),
                              behavior: HitTestBehavior.opaque,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                child: AnimatedContainer(
                                  duration: AppMotion.duration(
                                    context,
                                    const Duration(milliseconds: 180),
                                  ),
                                  width: i == _activeIndex ? 24 : 6,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: i == _activeIndex
                                        ? Colors.white
                                        : Colors.white.withValues(alpha: 0.34),
                                    borderRadius:
                                        BorderRadius.circular(AppRadii.pill),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // ── Left / Right carousel navigation arrows (DAZN style) ──────────
            if (widget.items.length > 1 && !widget.isMobile) ...[
              Positioned(
                left: 12,
                top: 0,
                bottom: 0,
                child: Center(
                  child: ExcludeFocus(
                    child: _HeroNavArrowButton(
                      icon: Icons.chevron_left_rounded,
                      tooltip: 'Noticia anterior',
                      highlightedExternally: _focused,
                      onTap: () => _step(-1),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 12,
                top: 0,
                bottom: 0,
                child: Center(
                  child: ExcludeFocus(
                    child: _HeroNavArrowButton(
                      icon: Icons.chevron_right_rounded,
                      tooltip: 'Siguiente noticia',
                      highlightedExternally: _focused,
                      onTap: () => _step(1),
                    ),
                  ),
                ),
              ),
            ] else if (widget.items.length > 1 && widget.isMobile) ...[
              Positioned(
                right: 12,
                bottom: 12,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _HeroNavArrowButton(
                      icon: Icons.chevron_left_rounded,
                      tooltip: 'Noticia anterior',
                      compact: true,
                      onTap: () => _step(-1),
                    ),
                    const SizedBox(width: 6),
                    _HeroNavArrowButton(
                      icon: Icons.chevron_right_rounded,
                      tooltip: 'Siguiente noticia',
                      compact: true,
                      onTap: () => _step(1),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        ),
      ),
    );

    if (widget.isMobile) return bannerCard;

    return Focus(
      focusNode: _effectiveFocusNode,
      onFocusChange: (focused) {
        if (_focused != focused) {
          setState(() => _focused = focused);
        }
      },
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.arrowUp && widget.onFocusHeader != null) {
          widget.onFocusHeader!();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowDown && widget.onMoveDown != null) {
          widget.onMoveDown!();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowLeft) {
          if (widget.items.length > 1) _step(-1);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowRight) {
          if (widget.items.length > 1) _step(1);
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent &&
            (key == LogicalKeyboardKey.enter ||
                key == LogicalKeyboardKey.numpadEnter ||
                key == LogicalKeyboardKey.select ||
                key == LogicalKeyboardKey.gameButtonA)) {
          if (widget.items.length > 1) _step(1);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: bannerCard,
    );
  }
}

class _HeroNavArrowButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool compact;
  final bool highlightedExternally;
  final VoidCallback onTap;

  const _HeroNavArrowButton({
    required this.icon,
    required this.tooltip,
    this.compact = false,
    this.highlightedExternally = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final dim = compact ? 30.0 : 36.0;
    return Semantics(
      button: true,
      label: tooltip,
      child: TvFocusable(
        onTap: onTap,
        builder: (context, highlighted, focused) {
          final showAccent = focused || highlightedExternally;
          return AnimatedContainer(
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 110),
            ),
            width: dim,
            height: dim,
            decoration: BoxDecoration(
              color: showAccent
                  ? AppColors.surfaceLift
                  : (highlighted
                      ? AppColors.canvas.withValues(alpha: 0.82)
                      : AppColors.canvas.withValues(alpha: 0.54)),
              shape: BoxShape.circle,
              border: Border.all(
                color: showAccent
                    ? AppColors.focusRing
                    : Colors.white.withValues(alpha: highlighted ? 0.34 : 0.18),
                width: showAccent ? 1.8 : 1.0,
              ),
            ),
            child: Icon(
              icon,
              size: compact ? 18 : 22,
              color: Colors.white,
            ),
          );
        },
      ),
    );
  }
}
