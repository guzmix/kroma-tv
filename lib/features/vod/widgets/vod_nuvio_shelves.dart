import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/platform_capabilities.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/vod_item.dart';
import '../../../data/services/vod_taxonomy.dart';
import '../vod_detail_logic.dart';
import 'vod_poster_card.dart';

/// Handle allowing parent vertical navigation to jump straight to the leftmost
/// card (index 0) of a [NuvioHorizontalShelf].
class NuvioShelfFocusHandle {
  VoidCallback? _focusLeftmost;

  void focusLeftmost() => _focusLeftmost?.call();
}

/// Clean editorial horizontal shelf: unboxed header, quiet optional subtitle text,
/// borderless "Ver todo" action, extra vertical scale headroom, and deterministic
/// leftmost-card vertical focus navigation.
class NuvioHorizontalShelf extends StatefulWidget {
  final String title;
  final String? badgeText;
  final String? eyebrowTag;
  final bool spotlightSurface;
  final VoidCallback? onSeeAll;
  final double height;
  final double bottomPadding;
  final double ensureVisibleAlignment;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double itemScrollStep;
  final NuvioShelfFocusHandle? focusHandle;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  const NuvioHorizontalShelf({
    super.key,
    required this.title,
    this.badgeText,
    this.eyebrowTag,
    this.spotlightSurface = false,
    this.onSeeAll,
    required this.height,
    this.bottomPadding = 8.0,
    this.ensureVisibleAlignment = 0.32,
    required this.itemCount,
    required this.itemBuilder,
    this.itemScrollStep = 560,
    this.focusHandle,
    this.onMoveUp,
    this.onMoveDown,
  });

  @override
  State<NuvioHorizontalShelf> createState() => _NuvioHorizontalShelfState();
}

class _NuvioHorizontalShelfState extends State<NuvioHorizontalShelf> {
  final ScrollController _scrollCtrl = ScrollController();
  final FocusNode _listFocusNode = FocusNode(
    debugLabel: 'ShelfListGroup',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final ValueNotifier<({bool hovered, bool left, bool right})> _arrowNotifier =
      ValueNotifier<({bool hovered, bool left, bool right})>(
    (hovered: false, left: false, right: true),
  );
  bool _hasScrollListener = false;

  @override
  void initState() {
    super.initState();
    widget.focusHandle?._focusLeftmost = _focusLeftmostItem;
    if (!PlatformCapabilities.isAndroid) {
      _hasScrollListener = true;
      _scrollCtrl.addListener(_syncArrowVisibility);
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrowVisibility());
    }
  }

  @override
  void didUpdateWidget(covariant NuvioHorizontalShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusHandle != widget.focusHandle) {
      if (oldWidget.focusHandle?._focusLeftmost == _focusLeftmostItem) {
        oldWidget.focusHandle?._focusLeftmost = null;
      }
      widget.focusHandle?._focusLeftmost = _focusLeftmostItem;
    }
    if (_hasScrollListener && oldWidget.itemCount != widget.itemCount) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrowVisibility());
    }
  }

  void _focusLeftmostItem() {
    if (!mounted || widget.itemCount == 0) return;

    void focusNow() {
      if (!mounted) return;
      final candidates = _listFocusNode.descendants
          .where((n) => n.canRequestFocus && !n.skipTraversal)
          .toList();
      if (candidates.isEmpty) return;
      candidates.sort((a, b) => a.rect.left.compareTo(b.rect.left));
      candidates.first.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Scrollable.ensureVisible(
          context,
          alignment: widget.ensureVisibleAlignment,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
        );
      });
    }

    if (_scrollCtrl.hasClients && _scrollCtrl.offset > 2.0) {
      _scrollCtrl.jumpTo(0.0);
      WidgetsBinding.instance.addPostFrameCallback((_) => focusNow());
      WidgetsBinding.instance.scheduleFrame();
    } else {
      focusNow();
    }
  }

  void _syncArrowVisibility() {
    if (!mounted || !_scrollCtrl.hasClients) return;
    final pos = _scrollCtrl.position;
    final left = pos.pixels > 8;
    final right = pos.pixels < (pos.maxScrollExtent - 8);
    final cur = _arrowNotifier.value;
    if (left != cur.left || right != cur.right) {
      _arrowNotifier.value = (hovered: cur.hovered, left: left, right: right);
    }
  }

  void _setHovered(bool hovered) {
    final cur = _arrowNotifier.value;
    if (cur.hovered != hovered) {
      _arrowNotifier.value = (hovered: hovered, left: cur.left, right: cur.right);
    }
  }

  void _scrollBy(double delta) {
    if (!_scrollCtrl.hasClients) return;
    final target = (_scrollCtrl.offset + delta).clamp(
      0.0,
      _scrollCtrl.position.maxScrollExtent,
    );
    _scrollCtrl.animateTo(
      target,
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    if (widget.focusHandle?._focusLeftmost == _focusLeftmostItem) {
      widget.focusHandle?._focusLeftmost = null;
    }
    _listFocusNode.dispose();
    if (_hasScrollListener) {
      _scrollCtrl.removeListener(_syncArrowVisibility);
    }
    _arrowNotifier.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.itemCount == 0) return const SizedBox.shrink();
    final isAndroid = PlatformCapabilities.isAndroid;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            isAndroid ? 22 : 28,
            20,
            isAndroid ? 22 : 28,
            4,
          ),
          child: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: isAndroid ? 17 : 19,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.25,
              color: AppColors.ink,
            ),
          ),
        ),
        SizedBox(
          height: widget.height + 8 + widget.bottomPadding,
          child: Focus(
            focusNode: _listFocusNode,
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, event) {
              if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                return KeyEventResult.ignored;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                  widget.onMoveDown != null) {
                widget.onMoveDown!();
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                  widget.onMoveUp != null) {
                widget.onMoveUp!();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: FocusTraversalGroup(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  ListView.separated(
                    controller: _scrollCtrl,
                    scrollDirection: Axis.horizontal,
                    clipBehavior: Clip.none,
                    scrollCacheExtent: ScrollCacheExtent.pixels(
                      isAndroid ? 220 : 480,
                    ),
                    padding: EdgeInsets.fromLTRB(
                      isAndroid ? 22 : 28,
                      8,
                      isAndroid ? 22 : 28,
                      widget.bottomPadding,
                    ),
                    itemCount: widget.itemCount,
                    separatorBuilder: (_, _) =>
                        SizedBox(width: isAndroid ? 12 : 14),
                    itemBuilder: widget.itemBuilder,
                  ),
                  if (!isAndroid)
                    Positioned.fill(
                      child: ValueListenableBuilder<
                          ({bool hovered, bool left, bool right})>(
                        valueListenable: _arrowNotifier,
                        builder: (context, arrows, _) {
                          if (!arrows.hovered ||
                              (!arrows.left && !arrows.right)) {
                            return const SizedBox.shrink();
                          }
                          return Stack(
                            clipBehavior: Clip.none,
                            children: [
                              if (arrows.left)
                                Positioned(
                                  left: 8,
                                  top: 0,
                                  bottom: 16,
                                  child: Center(
                                    child: _ScrollArrowButton(
                                      icon: Icons.chevron_left_rounded,
                                      onTap: () =>
                                          _scrollBy(-widget.itemScrollStep),
                                    ),
                                  ),
                                ),
                              if (arrows.right)
                                Positioned(
                                  right: 8,
                                  top: 0,
                                  bottom: 16,
                                  child: Center(
                                    child: _ScrollArrowButton(
                                      icon: Icons.chevron_right_rounded,
                                      onTap: () =>
                                          _scrollBy(widget.itemScrollStep),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );

    return RepaintBoundary(
      child: isAndroid
          ? content
          : MouseRegion(
              onEnter: (_) => _setHovered(true),
              onExit: (_) => _setHovered(false),
              child: content,
            ),
    );
  }
}

/// Netflix-style outlined rank numeral tucked cleanly to the left of a poster card.
class RankedPosterCard extends StatelessWidget {
  static final Paint _top3StrokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.6
    ..color = AppColors.ink.withValues(alpha: 0.72);
  static final Paint _defaultStrokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.6
    ..color = AppColors.inkMuted;

  final int rank;
  final Widget posterCard;

  const RankedPosterCard({
    super.key,
    required this.rank,
    required this.posterCard,
  });

  @override
  Widget build(BuildContext context) {
    final rankStr = '$rank';
    final isDoubleDigit = rank >= 10;
    final numeralWidth = isDoubleDigit ? 78.0 : 54.0;
    final fontSize = isDoubleDigit ? 102.0 : 122.0;

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        SizedBox(
          width: numeralWidth,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Align(
              alignment: Alignment.bottomRight,
              child: Transform.translate(
                offset: const Offset(10, 0),
                child: Stack(
                  children: [
                    Text(
                      rankStr,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontFamily: AppFonts.display,
                        fontSize: fontSize,
                        fontWeight: FontWeight.w700,
                        height: 0.82,
                        letterSpacing: isDoubleDigit ? -4.5 : -2.0,
                        foreground:
                            rank <= 3 ? _top3StrokePaint : _defaultStrokePaint,
                      ),
                    ),
                    Text(
                      rankStr,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontFamily: AppFonts.display,
                        fontSize: fontSize,
                        fontWeight: FontWeight.w700,
                        height: 0.82,
                        letterSpacing: isDoubleDigit ? -4.5 : -2.0,
                        color: AppColors.canvas,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        posterCard,
      ],
    );
  }
}

/// Wide 16:9 cinema backdrop card for atmospheric curated shelves.
/// Displays official transparent artwork logos (when available) instead of
/// stamping titles in the UI font over the backdrop.
class LandscapeShowcaseCard extends StatefulWidget {
  final String title;
  final String? logoUrl;
  final String? backdropUrl;
  final String? posterUrl;
  final int? year;
  final double? rating;
  final String? subtitle;
  final String? plot;
  final bool isFavorite;
  final double width;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;
  final VoidCallback? onNeedMetadata;
  final bool metadataFetched;

  const LandscapeShowcaseCard({
    super.key,
    required this.title,
    this.logoUrl,
    required this.backdropUrl,
    required this.posterUrl,
    required this.year,
    required this.rating,
    this.subtitle,
    this.plot,
    required this.isFavorite,
    this.width = 316,
    required this.onTap,
    required this.onToggleFavorite,
    this.onNeedMetadata,
    required this.metadataFetched,
  });

  @override
  State<LandscapeShowcaseCard> createState() => _LandscapeShowcaseCardState();
}

class _LandscapeShowcaseCardState extends State<LandscapeShowcaseCard> {
  static const Duration _dwellDelay = Duration(milliseconds: 3000);
  bool _requestedMeta = false;
  bool _isActive = false;
  bool _showDetails = false;
  Timer? _dwellTimer;

  @override
  void initState() {
    super.initState();
    if (!PlatformCapabilities.isAndroid) {
      _triggerLazyEnrichment();
    }
  }

  @override
  void dispose() {
    _dwellTimer?.cancel();
    super.dispose();
  }

  void _triggerLazyEnrichment() {
    if (!_requestedMeta &&
        !widget.metadataFetched &&
        widget.onNeedMetadata != null) {
      _requestedMeta = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onNeedMetadata!();
      });
    }
  }

  void _syncActiveState(bool active) {
    if (active == _isActive) return;
    _isActive = active;
    if (active) {
      _dwellTimer?.cancel();
      _dwellTimer = Timer(_dwellDelay, () {
        if (!mounted || !_isActive) return;
        _triggerLazyEnrichment();
        setState(() => _showDetails = true);
      });
    } else {
      _dwellTimer?.cancel();
      _dwellTimer = null;
      if (_showDetails && mounted) {
        setState(() => _showDetails = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = PlatformCapabilities.isAndroid;
    final imgUrl = (widget.backdropUrl != null &&
            widget.backdropUrl!.startsWith('http'))
        ? widget.backdropUrl
        : widget.posterUrl;
    final hasLogo =
        widget.logoUrl != null && widget.logoUrl!.startsWith('http');

    return RepaintBoundary(
      child: SizedBox(
        width: widget.width,
        child: TvFocusable(
          onFocusChange: (focused) {
            if (!focused) {
              _isActive = false;
              _dwellTimer?.cancel();
              _dwellTimer = null;
              if (_showDetails && mounted) {
                setState(() => _showDetails = false);
              }
            }
          },
          onTap: () {
            _dwellTimer?.cancel();
            widget.onTap();
          },
          builder: (context, highlighted, focused) {
            final active = highlighted || focused;
            if (isAndroid && focused) _triggerLazyEnrichment();
            if (active != _isActive) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _syncActiveState(active);
              });
            }
            final showExpandedInfo = _showDetails && active;

            final card = AnimatedContainer(
              duration: AppMotion.duration(
                context,
                const Duration(milliseconds: 180),
              ),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: active
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.08),
                  width: active ? 2.2 : 1.0,
                ),
                boxShadow: (!isAndroid && active)
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.65),
                          blurRadius: 22,
                          offset: const Offset(0, 10),
                        ),
                      ]
                    : null,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(active ? 9.8 : 11),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (imgUrl != null && imgUrl.startsWith('http'))
                      CachedNetworkImage(
                        imageUrl: imgUrl,
                        fit: BoxFit.cover,
                        alignment: const Alignment(0, -0.35),
                        memCacheWidth: isAndroid ? 480 : 680,
                        filterQuality: isAndroid
                            ? FilterQuality.low
                            : FilterQuality.medium,
                        fadeInDuration: isAndroid
                            ? Duration.zero
                            : const Duration(milliseconds: 140),
                        fadeOutDuration: Duration.zero,
                        errorWidget: (_, _, _) => Container(
                          color: AppColors.surfaceElevated,
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.movie_outlined,
                            color: AppColors.inkMuted,
                          ),
                        ),
                      )
                    else
                      Container(color: AppColors.surfaceElevated),

                    // Bottom cinema vignette — deepens smoothly when dwell reveals metadata
                    AnimatedContainer(
                      duration: AppMotion.duration(
                        context,
                        const Duration(milliseconds: 200),
                      ),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: showExpandedInfo
                              ? const [0.0, 0.25, 0.62, 1.0]
                              : const [0.0, 0.45, 1.0],
                          colors: showExpandedInfo
                              ? [
                                  AppColors.canvas.withValues(alpha: 0.16),
                                  AppColors.canvas.withValues(alpha: 0.52),
                                  AppColors.canvas.withValues(alpha: 0.90),
                                  AppColors.canvas.withValues(alpha: 0.97),
                                ]
                              : [
                                  Colors.transparent,
                                  Colors.transparent,
                                  Colors.black.withValues(alpha: 0.80),
                                ],
                        ),
                      ),
                    ),

                    if (active || widget.isFavorite)
                      Positioned(
                        right: 8,
                        top: 8,
                        child: GestureDetector(
                          onTap: widget.onToggleFavorite,
                          child: Container(
                            padding: const EdgeInsets.all(5.5),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.62),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.16),
                              ),
                            ),
                            child: Icon(
                              widget.isFavorite
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              size: 14,
                              color: widget.isFavorite
                                  ? AppColors.onAirRed
                                  : Colors.white,
                            ),
                          ),
                        ),
                      ),

                    Positioned(
                      left: 14,
                      right: 14,
                      bottom: 12,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (hasLogo)
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: showExpandedInfo ? 34 : 46,
                                maxWidth: widget.width * 0.66,
                              ),
                              child: CachedNetworkImage(
                                imageUrl: widget.logoUrl!,
                                fit: BoxFit.contain,
                                alignment: Alignment.bottomLeft,
                                memCacheHeight: 120,
                                maxHeightDiskCache: 160,
                                fadeInDuration: isAndroid
                                    ? Duration.zero
                                    : const Duration(milliseconds: 140),
                                fadeOutDuration: Duration.zero,
                                placeholder: (_, _) => const SizedBox.shrink(),
                                errorWidget: (_, _, _) =>
                                    const SizedBox.shrink(),
                              ),
                            ),
                          AnimatedSize(
                            duration: AppMotion.duration(
                              context,
                              const Duration(milliseconds: 200),
                            ),
                            curve: Curves.easeOutCubic,
                            alignment: Alignment.bottomLeft,
                            child: showExpandedInfo
                                ? Padding(
                                    padding: EdgeInsets.only(
                                      top: hasLogo ? 8 : 0,
                                    ),
                                    child: VodInlineMetadataFooter(
                                      title: widget.title,
                                      showTitle: !hasLogo,
                                      year: widget.year,
                                      rating: widget.rating,
                                      genres: widget.subtitle,
                                      plot: widget.plot,
                                      maxPlotLines: 2,
                                      compact: true,
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );

            if (isAndroid) return card;
            return AnimatedScale(
              scale: active ? 1.03 : 1.0,
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              child: card,
            );
          },
        ),
      ),
    );
  }
}

class _ScrollArrowButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _ScrollArrowButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: AppColors.canvas.withValues(alpha: 0.82),
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.5),
                blurRadius: 12,
              ),
            ],
          ),
          child: Icon(icon, color: AppColors.ink, size: 22),
        ),
      ),
    );
  }
}

/// Cinema 16:9 "Continue Watching" card aligned with [LandscapeShowcaseCard]:
/// - Official transparent artwork logo over the cinema backdrop (never stamping
///   the title in UI font on top of the art; falls back cleanly below the card).
/// - Unboxed single-line progress/episode caption underneath the 16:9 frame.
/// - Smooth 3-second dwell reveal (both hover and keyboard/D-Pad focus) showing
///   unified rating, year, localized Spanish genres, and synopsis inline.
/// - Context menu via right-click or hover `⋮` on Desktop, hold OK on TV.
class ContinueWatchingCard extends StatefulWidget {
  final VodItem item;
  final String? logoUrl;
  final double? width;
  final VoidCallback onTap;
  final VoidCallback? onPlayFromStart;
  final VoidCallback? onMoreInfo;
  final VoidCallback? onRemove;
  final VoidCallback? onNeedMetadata;

  const ContinueWatchingCard({
    super.key,
    required this.item,
    this.logoUrl,
    this.width,
    required this.onTap,
    this.onPlayFromStart,
    this.onMoreInfo,
    this.onRemove,
    this.onNeedMetadata,
  });

  @override
  State<ContinueWatchingCard> createState() => _ContinueWatchingCardState();
}

class _ContinueWatchingCardState extends State<ContinueWatchingCard> {
  static const Duration _dwellDelay = Duration(milliseconds: 3000);

  bool _menuOpen = false;
  DateTime? _suppressTapUntil;
  bool _requestedMeta = false;
  bool _isActive = false;
  bool _showDetails = false;
  bool _logoFailed = false;
  Timer? _dwellTimer;

  String? get _resolvedLogoUrl {
    final explicit = widget.logoUrl?.trim();
    if (explicit != null && explicit.startsWith('http')) return explicit;
    return VodDetailLogic.titleLogoUrl(widget.item.imdbId);
  }

  bool get _needsEnrichment {
    final hasImdb = widget.item.imdbId != null &&
        widget.item.imdbId!.trim().isNotEmpty;
    final hasPlot = widget.item.plot != null &&
        widget.item.plot!.trim().isNotEmpty;
    return !widget.item.metadataFetched || !hasImdb || !hasPlot;
  }

  @override
  void initState() {
    super.initState();
    if (!PlatformCapabilities.isAndroid) {
      _triggerLazyEnrichment();
    }
  }

  @override
  void didUpdateWidget(covariant ContinueWatchingCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldLogo = oldWidget.logoUrl ?? VodDetailLogic.titleLogoUrl(oldWidget.item.imdbId);
    final newLogo = _resolvedLogoUrl;
    if (oldLogo != newLogo) {
      _logoFailed = false;
    }
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.seriesName != widget.item.seriesName) {
      _requestedMeta = false;
      _cancelDwell(resetDetails: true);
      if (!PlatformCapabilities.isAndroid) {
        _triggerLazyEnrichment();
      }
    }
  }

  @override
  void dispose() {
    _dwellTimer?.cancel();
    super.dispose();
  }

  void _triggerLazyEnrichment() {
    if (!_requestedMeta && _needsEnrichment && widget.onNeedMetadata != null) {
      _requestedMeta = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onNeedMetadata!();
      });
    }
  }

  void _syncActiveState(bool active) {
    if (active == _isActive) return;
    _isActive = active;
    if (active && !_menuOpen) {
      _dwellTimer?.cancel();
      _dwellTimer = Timer(_dwellDelay, () {
        if (!mounted || !_isActive || _menuOpen) return;
        _triggerLazyEnrichment();
        setState(() => _showDetails = true);
      });
    } else {
      _cancelDwell(resetDetails: true);
    }
  }

  void _cancelDwell({required bool resetDetails}) {
    _dwellTimer?.cancel();
    _dwellTimer = null;
    if (resetDetails && _showDetails && mounted) {
      setState(() => _showDetails = false);
    }
  }

  void _handleCardTap() {
    if (_menuOpen) return;
    final until = _suppressTapUntil;
    if (until != null && DateTime.now().isBefore(until)) return;
    _cancelDwell(resetDetails: true);
    widget.onTap();
  }

  Future<void> _openContextMenu([Offset? globalPos]) async {
    if (_menuOpen) return;
    _cancelDwell(resetDetails: true);
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;

    Offset anchor;
    if (globalPos != null) {
      anchor = globalPos;
    } else {
      final box = context.findRenderObject() as RenderBox?;
      if (box != null) {
        anchor = box.localToGlobal(
          Offset(box.size.width * 0.65, box.size.height * 0.4),
        );
      } else {
        anchor = overlay.size.center(Offset.zero);
      }
    }

    _menuOpen = true;
    String? selected;
    try {
      selected = await showMenu<String>(
        context: context,
        color: AppColors.surfaceElevated,
        constraints: const BoxConstraints(minWidth: 220, maxWidth: 320),
        position: RelativeRect.fromLTRB(
          anchor.dx,
          anchor.dy,
          overlay.size.width - anchor.dx,
          overlay.size.height - anchor.dy,
        ),
        items: [
          PopupMenuItem<String>(
            value: 'resume',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.play_arrow_rounded,
                  size: 17,
                  color: AppColors.ink,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    widget.item.hasResume ? 'Reanudar' : 'Empezar',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          if (widget.onPlayFromStart != null && widget.item.hasResume)
            const PopupMenuItem<String>(
              value: 'restart',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.replay_rounded,
                    size: 16,
                    color: AppColors.inkSecondary,
                  ),
                  SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      'Ver desde el inicio',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          if (widget.onMoreInfo != null)
            const PopupMenuItem<String>(
              value: 'info',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: AppColors.inkSecondary,
                  ),
                  SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      'Más información',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          if (widget.onRemove != null) ...[
            const PopupMenuDivider(),
            const PopupMenuItem<String>(
              value: 'remove',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.delete_outline_rounded,
                    size: 16,
                    color: AppColors.onAirRed,
                  ),
                  SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      'Eliminar de continuar viendo',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppColors.onAirRed),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      );
    } finally {
      _menuOpen = false;
      _suppressTapUntil = DateTime.now().add(const Duration(milliseconds: 350));
    }

    if (!mounted || selected == null) return;
    switch (selected) {
      case 'resume':
        widget.onTap();
      case 'restart':
        widget.onPlayFromStart?.call();
      case 'info':
        widget.onMoreInfo?.call();
      case 'remove':
        widget.onRemove?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = PlatformCapabilities.isAndroid;
    final cardWidth = widget.width ?? (isAndroid ? 308.0 : 364.0);
    final img = (widget.item.backdropUrl != null &&
            widget.item.backdropUrl!.startsWith('http'))
        ? widget.item.backdropUrl
        : widget.item.posterUrl;
    final logoUrl = _resolvedLogoUrl;
    final hasLogo = logoUrl != null && !_logoFailed;
    final isEp = widget.item.contentType == MediaContentType.series;
    final displayTitle = isEp
        ? (widget.item.seriesName ?? widget.item.cleanTitle)
        : widget.item.cleanTitle;
    final rem = widget.item.hasResume
        ? widget.item.remainingTimeLabel
        : (isEp ? 'Siguiente · 0:00' : '');
    final hasOptions = widget.onMoreInfo != null ||
        widget.onRemove != null ||
        widget.onPlayFromStart != null;
    final unifiedRating = VodTaxonomy.effectiveQualityRating(
      widget.item.rating,
      widget.item.imdbRating,
      widget.item.tmdbRating,
    );
    final genresLabel = widget.item.genres ??
        (widget.item.canonicalGenre != 'Otros'
            ? widget.item.canonicalGenre
            : null);

    return RepaintBoundary(
      child: SizedBox(
        width: cardWidth,
        child: TvFocusable(
          onFocusChange: (focused) {
            if (!focused) {
              _isActive = false;
              _cancelDwell(resetDetails: true);
            }
          },
          onTap: _handleCardTap,
          onLongPress: hasOptions ? () => _openContextMenu() : null,
          onSecondaryTapPosition:
              hasOptions ? (pos) => _openContextMenu(pos) : null,
          builder: (context, highlighted, focused) {
            final active = highlighted || focused;
            if (isAndroid && focused) _triggerLazyEnrichment();
            if (active != _isActive) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _syncActiveState(active);
              });
            }
            final showExpandedInfo = _showDetails && active && !_menuOpen;

            final frame = TweenAnimationBuilder<double>(
              tween: Tween<double>(end: showExpandedInfo ? 1.0 : 0.0),
              duration: AppMotion.duration(
                context,
                Duration(milliseconds: showExpandedInfo ? 380 : 260),
              ),
              curve: showExpandedInfo
                  ? Curves.easeOutQuart
                  : Curves.easeInOutCubic,
              builder: (context, t, _) {
                final infoOpacity = ((t - 0.25) / 0.75).clamp(0.0, 1.0);
                final logoMaxHeight = lerpDouble(44.0, 30.0, t)!;

                return AnimatedContainer(
                  duration: AppMotion.duration(
                    context,
                    const Duration(milliseconds: 180),
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: active
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.08),
                      width: active ? 2.2 : 1.0,
                    ),
                    boxShadow: (!isAndroid && active)
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.65),
                              blurRadius: 22,
                              offset: const Offset(0, 10),
                            ),
                          ]
                        : null,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(active ? 9.8 : 11),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (img != null && img.startsWith('http'))
                          CachedNetworkImage(
                            imageUrl: img,
                            fit: BoxFit.cover,
                            alignment: const Alignment(0, -0.35),
                            memCacheWidth: isAndroid ? 480 : 680,
                            filterQuality: isAndroid
                                ? FilterQuality.low
                                : FilterQuality.medium,
                            fadeInDuration: isAndroid
                                ? Duration.zero
                                : const Duration(milliseconds: 140),
                            fadeOutDuration: Duration.zero,
                            errorWidget: (_, _, _) => Container(
                              color: AppColors.surfaceElevated,
                              alignment: Alignment.center,
                              child: const Icon(
                                Icons.movie_outlined,
                                color: AppColors.inkMuted,
                              ),
                            ),
                          )
                        else
                          Container(
                            color: AppColors.surfaceElevated,
                            alignment: Alignment.center,
                            child: Icon(
                              isEp
                                  ? Icons.tv_rounded
                                  : Icons.movie_outlined,
                              color: AppColors.inkMuted,
                              size: 28,
                            ),
                          ),

                        // Bottom cinema vignette — deepens smoothly on 3s dwell
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: [
                                0.0,
                                lerpDouble(0.45, 0.24, t)!,
                                lerpDouble(0.76, 0.62, t)!,
                                1.0,
                              ],
                              colors: [
                                AppColors.canvas.withValues(
                                  alpha: lerpDouble(0.0, 0.18, t)!,
                                ),
                                AppColors.canvas.withValues(
                                  alpha: lerpDouble(0.0, 0.56, t)!,
                                ),
                                AppColors.canvas.withValues(
                                  alpha: lerpDouble(0.38, 0.90, t)!,
                                ),
                                AppColors.canvas.withValues(
                                  alpha: lerpDouble(0.84, 0.97, t)!,
                                ),
                              ],
                            ),
                          ),
                        ),

                        // Top-right options trigger on hover
                        if (hasOptions && highlighted)
                          Positioned(
                            right: 8,
                            top: 8,
                            child: Tooltip(
                              message: 'Opciones (clic derecho)',
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTapUp: (details) =>
                                    _openContextMenu(details.globalPosition),
                                onTap: () {},
                                child: Container(
                                  padding: const EdgeInsets.all(5.5),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.62),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.16),
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.more_vert_rounded,
                                    size: 15,
                                    color: AppColors.ink,
                                  ),
                                ),
                              ),
                            ),
                          ),

                        // Subtle bottom-right play indicator on active (never blocks faces)
                        if (active && t < 0.25)
                          Positioned(
                            right: 12,
                            bottom: widget.item.watchProgress > 0 ? 12 : 10,
                            child: Opacity(
                              opacity: (1.0 - t * 4.0).clamp(0.0, 1.0),
                              child: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.62),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.22),
                                  ),
                                ),
                                child: const Icon(
                                  Icons.play_arrow_rounded,
                                  color: AppColors.ink,
                                  size: 20,
                                ),
                              ),
                            ),
                          ),

                        // Official transparent artwork logo + smooth 3s dwell metadata
                        Positioned(
                          left: 14,
                          right: active && t < 0.25 ? 54 : 14,
                          bottom: widget.item.watchProgress > 0 ? 12 : 10,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (hasLogo)
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxHeight: logoMaxHeight,
                                    maxWidth: cardWidth * 0.66,
                                  ),
                                  child: CachedNetworkImage(
                                    imageUrl: logoUrl,
                                    fit: BoxFit.contain,
                                    alignment: Alignment.bottomLeft,
                                    memCacheHeight: 120,
                                    maxHeightDiskCache: 160,
                                    fadeInDuration: isAndroid
                                        ? Duration.zero
                                        : const Duration(milliseconds: 140),
                                    fadeOutDuration: Duration.zero,
                                    placeholder: (_, _) =>
                                        const SizedBox.shrink(),
                                    errorWidget: (_, _, _) {
                                      WidgetsBinding.instance
                                          .addPostFrameCallback((_) {
                                        if (mounted && !_logoFailed) {
                                          setState(() => _logoFailed = true);
                                        }
                                      });
                                      return const SizedBox.shrink();
                                    },
                                  ),
                                ),
                              if (infoOpacity > 0.01)
                                ClipRect(
                                  child: Align(
                                    alignment: Alignment.bottomLeft,
                                    heightFactor: t.clamp(0.0, 1.0),
                                    child: Opacity(
                                      opacity: infoOpacity,
                                      child: Transform.translate(
                                        offset: Offset(
                                          0,
                                          (1.0 - infoOpacity) * 6,
                                        ),
                                        child: Padding(
                                          padding: EdgeInsets.only(
                                            top: hasLogo ? 6 : 0,
                                          ),
                                          child: VodInlineMetadataFooter(
                                            title: displayTitle,
                                            showTitle: !hasLogo,
                                            year: widget.item.year,
                                            rating: unifiedRating,
                                            genres: genresLabel,
                                            plot: widget.item.plot,
                                            maxPlotLines: 2,
                                            compact: true,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),

                        // Progress track flush at bottom edge of the 16:9 frame
                        if (widget.item.watchProgress > 0)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: LinearProgressIndicator(
                              value: widget.item.watchProgress.clamp(0.05, 1.0),
                              minHeight: 3,
                              backgroundColor: Colors.white24,
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                AppColors.signalAmber,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            );

            final card = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: frame),
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 7, 2, 0),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 18),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        if (!hasLogo) ...[
                          Flexible(
                            child: Text(
                              displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.ink,
                                height: 1.2,
                              ),
                            ),
                          ),
                          if (isEp || rem.isNotEmpty) const SizedBox(width: 10),
                        ],
                        if (isEp) ...[
                          Text(
                            widget.item.episodeCode,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                              color: AppColors.signalAmber,
                              height: 1.2,
                            ),
                          ),
                          if (rem.isNotEmpty) const SizedBox(width: 8),
                        ],
                        if (rem.isNotEmpty)
                          hasLogo
                              ? Flexible(
                                  child: Text(
                                    rem,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                      color: AppColors.inkSecondary,
                                      height: 1.2,
                                    ),
                                  ),
                                )
                              : Text(
                                  rem,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                    color: AppColors.inkSecondary,
                                    height: 1.2,
                                  ),
                                ),
                      ],
                    ),
                  ),
                ),
              ],
            );

            if (isAndroid) return card;
            return AnimatedScale(
              scale: active ? 1.03 : 1.0,
              duration: AppMotion.duration(
                context,
                const Duration(milliseconds: 140),
              ),
              curve: Curves.easeOutCubic,
              child: card,
            );
          },
        ),
      ),
    );
  }
}

/// Restrained Streaming Platform card: zero resting borders, unboxed tabular count.
class StreamingPlatformCard extends StatefulWidget {
  final String platform;
  final int count;
  final VoidCallback onTap;

  const StreamingPlatformCard({
    super.key,
    required this.platform,
    required this.count,
    required this.onTap,
  });

  @override
  State<StreamingPlatformCard> createState() => _StreamingPlatformCardState();
}

class _StreamingPlatformCardState extends State<StreamingPlatformCard> {
  @override
  Widget build(BuildContext context) {
    final bgColors = _platformSurface(widget.platform);
    final isAndroid = PlatformCapabilities.isAndroid;

    return RepaintBoundary(
      child: TvFocusable(
        onTap: widget.onTap,
        builder: (context, highlighted, focused) {
          final card = AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: isAndroid ? 224 : 256,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: bgColors,
              ),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: highlighted
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.08),
                width: highlighted ? 2.2 : 1.0,
              ),
            ),
            child: Stack(
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _buildBrandWordmark(widget.platform),
                  ),
                ),
                Positioned(
                  right: 12,
                  bottom: 9,
                  child: Text(
                    '${widget.count}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: AppColors.ink.withValues(alpha: 0.55),
                    ),
                  ),
                ),
              ],
            ),
          );
          if (isAndroid) return card;
          return AnimatedScale(
            scale: highlighted ? 1.02 : 1.0,
            duration: const Duration(milliseconds: 130),
            child: card,
          );
        },
      ),
    );
  }

  Widget _buildBrandWordmark(String name) {
    switch (name) {
      case 'Netflix':
        return const Text(
          'NETFLIX',
          style: TextStyle(
            fontFamily: AppFonts.display,
            fontSize: 38,
            fontWeight: FontWeight.w700,
            letterSpacing: 2.4,
            color: AppColors.brandNetflix,
          ),
        );
      case 'Prime Video':
        return const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'prime video',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
                color: AppColors.ink,
              ),
            ),
            SizedBox(height: 4),
            SizedBox(
              width: 60,
              height: 3,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.brandPrime,
                  borderRadius: BorderRadius.all(Radius.circular(3)),
                ),
              ),
            ),
          ],
        );
      case 'Disney+':
        return const Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              'Disney',
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
                fontStyle: FontStyle.italic,
                color: AppColors.ink,
              ),
            ),
            Text(
              '+',
              style: TextStyle(
                fontSize: 29,
                fontWeight: FontWeight.w700,
                color: AppColors.brandDisney,
              ),
            ),
          ],
        );
      case 'HBO Max':
        return const Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              'HBO',
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: AppColors.ink,
              ),
            ),
            SizedBox(width: 2),
            Text(
              'max',
              style: TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.w400,
                letterSpacing: -0.4,
                color: AppColors.brandHbo,
              ),
            ),
          ],
        );
      case 'Apple TV+':
        return const Text(
          'Apple TV+',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.5,
            color: AppColors.ink,
          ),
        );
      case 'Hulu':
        return const Text(
          'hulu',
          style: TextStyle(
            fontSize: 34,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
            color: AppColors.brandHulu,
          ),
        );
      default:
        return Text(
          name,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
          ),
        );
    }
  }

  List<Color> _platformSurface(String name) {
    switch (name) {
      case 'Netflix':
        return const [AppColors.shelfNetflixA, AppColors.shelfNetflixB];
      case 'Prime Video':
        return const [AppColors.shelfPrimeA, AppColors.shelfPrimeB];
      case 'Disney+':
        return const [AppColors.shelfDisneyA, AppColors.shelfDisneyB];
      case 'HBO Max':
        return const [AppColors.shelfHboA, AppColors.shelfHboB];
      case 'Apple TV+':
        return const [AppColors.shelfAppleA, AppColors.shelfAppleB];
      case 'Hulu':
        return const [AppColors.shelfHuluA, AppColors.shelfHuluB];
      default:
        return const [AppColors.surfaceElevated, AppColors.surface];
    }
  }
}

/// Calm cinematic Genre card: darkened photographic still + sentence-case label,
/// zero rainbow gradients, zero resting border, unboxed count.
class UnifiedGenreCard extends StatefulWidget {
  final GenreShelfCard card;
  final VoidCallback onTap;

  const UnifiedGenreCard({
    super.key,
    required this.card,
    required this.onTap,
  });

  @override
  State<UnifiedGenreCard> createState() => _UnifiedGenreCardState();
}

class _UnifiedGenreCardState extends State<UnifiedGenreCard> {
  @override
  Widget build(BuildContext context) {
    final img = widget.card.previewImageUrl;
    final isAndroid = PlatformCapabilities.isAndroid;

    return RepaintBoundary(
      child: TvFocusable(
        onTap: widget.onTap,
        builder: (context, highlighted, focused) {
          final card = AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: isAndroid ? 232 : 268,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: highlighted
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.08),
                width: highlighted ? 2.2 : 1.0,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(highlighted ? 9.8 : 11),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (img != null && img.startsWith('http'))
                    CachedNetworkImage(
                      imageUrl: img,
                      fit: BoxFit.cover,
                      alignment: const Alignment(0, -0.25),
                      memCacheWidth: isAndroid ? 260 : 380,
                      filterQuality:
                          isAndroid ? FilterQuality.low : FilterQuality.medium,
                      fadeInDuration: isAndroid
                          ? Duration.zero
                          : const Duration(milliseconds: 140),
                      fadeOutDuration: Duration.zero,
                      errorWidget: (_, _, _) => const SizedBox.shrink(),
                    ),
                  // Scrim replaces expensive Opacity saveLayer around image
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          AppColors.canvas.withValues(
                            alpha: highlighted ? 0.46 : 0.62,
                          ),
                          AppColors.canvas.withValues(alpha: 0.92),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: 12,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Expanded(
                          child: Text(
                            widget.card.genre,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${widget.card.count}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontFeatures: [FontFeature.tabularFigures()],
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
          if (isAndroid) return card;
          return AnimatedScale(
            scale: highlighted ? 1.02 : 1.0,
            duration: const Duration(milliseconds: 130),
            child: card,
          );
        },
      ),
    );
  }
}

/// Editorial Decade card: monochrome matte charcoal + monumental Barlow Condensed watermark,
/// zero rainbow gradients, zero resting border, unboxed count.
class DecadeShelfCard extends StatefulWidget {
  final String decadeId;
  final String label;
  final int count;
  final VoidCallback onTap;

  const DecadeShelfCard({
    super.key,
    required this.decadeId,
    required this.label,
    required this.count,
    required this.onTap,
  });

  @override
  State<DecadeShelfCard> createState() => _DecadeShelfCardState();
}

class _DecadeShelfCardState extends State<DecadeShelfCard> {
  String _bigMark(String id) {
    switch (id) {
      case '20s':
        return '20s';
      case '10s':
        return '10s';
      case '00s':
        return '00s';
      case '90s':
        return '90s';
      case '80s':
        return '80s';
      default:
        return '<80';
    }
  }

  @override
  Widget build(BuildContext context) {
    final bigText = _bigMark(widget.decadeId);
    final isAndroid = PlatformCapabilities.isAndroid;

    return RepaintBoundary(
      child: TvFocusable(
        onTap: widget.onTap,
        builder: (context, highlighted, focused) {
          final card = AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: isAndroid ? 214 : 244,
            decoration: BoxDecoration(
              color: highlighted ? AppColors.surfaceElevated : AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: highlighted
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.08),
                width: highlighted ? 2.2 : 1.0,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(highlighted ? 9.8 : 11),
              child: Stack(
                children: [
                  Positioned(
                    right: 12,
                    top: -10,
                    child: Text(
                      bigText,
                      style: TextStyle(
                        fontFamily: AppFonts.display,
                        fontSize: 88,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -1.5,
                        height: 0.95,
                        color: (highlighted
                                ? AppColors.signalAmber
                                : AppColors.ink)
                            .withValues(alpha: highlighted ? 0.22 : 0.10),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 14,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Expanded(
                          child: Text(
                            widget.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                        Text(
                          '${widget.count}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontFeatures: [FontFeature.tabularFigures()],
                            color: AppColors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
          if (isAndroid) return card;
          return AnimatedScale(
            scale: highlighted ? 1.02 : 1.0,
            duration: const Duration(milliseconds: 130),
            child: card,
          );
        },
      ),
    );
  }
}

/// Restrained editorial Director / Actor card matching Genres & Decades shelves.
/// Darkened still from their top film/series or subtle condensed monogram, zero boxes.
class PersonShelfCardTile extends StatelessWidget {
  final PersonShelfCard person;
  final VoidCallback onTap;

  const PersonShelfCardTile({
    super.key,
    required this.person,
    required this.onTap,
  });

  String _monogram(String fullName) {
    final parts = fullName.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    }
    return fullName.length >= 2
        ? fullName.substring(0, 2).toUpperCase()
        : fullName.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final img = person.previewImageUrl;
    final countLabel = person.count == 1 ? '1 título' : '${person.count} títulos';
    final isAndroid = PlatformCapabilities.isAndroid;

    return RepaintBoundary(
      child: TvFocusable(
        onTap: onTap,
        builder: (context, highlighted, focused) {
          final card = AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: isAndroid ? 228 : 260,
            decoration: BoxDecoration(
              color: highlighted ? AppColors.surfaceElevated : AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: highlighted
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.08),
                width: highlighted ? 2.2 : 1.0,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(highlighted ? 9.8 : 11),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (img != null && img.startsWith('http'))
                    CachedNetworkImage(
                      imageUrl: img,
                      fit: BoxFit.cover,
                      alignment: const Alignment(0, -0.25),
                      memCacheWidth: isAndroid ? 240 : 340,
                      filterQuality:
                          isAndroid ? FilterQuality.low : FilterQuality.medium,
                      fadeInDuration: isAndroid
                          ? Duration.zero
                          : const Duration(milliseconds: 140),
                      fadeOutDuration: Duration.zero,
                      errorWidget: (_, _, _) => const SizedBox.shrink(),
                    )
                  else
                    Positioned(
                      right: 12,
                      top: -6,
                      child: Text(
                        _monogram(person.name),
                        style: TextStyle(
                          fontFamily: AppFonts.display,
                          fontSize: 64,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink.withValues(alpha: 0.08),
                        ),
                      ),
                    ),
                  // Scrim replaces expensive Opacity saveLayer around image
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          AppColors.canvas.withValues(
                            alpha: highlighted ? 0.56 : 0.72,
                          ),
                          AppColors.canvas.withValues(alpha: 0.94),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: 12,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          person.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                person.isDirector ? 'Dirección' : 'Reparto',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: person.isDirector
                                      ? AppColors.signalAmber
                                      : AppColors.inkSecondary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              countLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                fontFeatures: [FontFeature.tabularFigures()],
                                color: AppColors.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
          if (isAndroid) return card;
          return AnimatedScale(
            scale: highlighted ? 1.02 : 1.0,
            duration: const Duration(milliseconds: 130),
            child: card,
          );
        },
      ),
    );
  }
}

/// Helper to build ordered major platform entries from database counts.
List<MapEntry<String, int>> orderedPlatformEntries(Map<String, int> counts) {
  final out = <MapEntry<String, int>>[];
  for (final p in VodTaxonomy.majorPlatforms) {
    final c = counts[p] ?? 0;
    if (c > 0) out.add(MapEntry(p, c));
  }
  for (final e in counts.entries) {
    if (e.key == 'Otros' || e.value <= 0) continue;
    if (!VodTaxonomy.majorPlatforms.contains(e.key)) {
      out.add(e);
    }
  }
  return out;
}
