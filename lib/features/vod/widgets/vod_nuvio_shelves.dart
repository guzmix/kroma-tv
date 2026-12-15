import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/platform_capabilities.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/vod_item.dart';
import '../../../data/services/vod_taxonomy.dart';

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
  final VoidCallback? onSeeAll;
  final double height;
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
    this.onSeeAll,
    required this.height,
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
  bool _hovered = false;
  bool _canScrollLeft = false;
  bool _canScrollRight = true;

  @override
  void initState() {
    super.initState();
    widget.focusHandle?._focusLeftmost = _focusLeftmostItem;
    _scrollCtrl.addListener(_syncArrowVisibility);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrowVisibility());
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
    if (oldWidget.itemCount != widget.itemCount) {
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
      Scrollable.ensureVisible(
        context,
        alignment: 0.32,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      );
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
    if (left != _canScrollLeft || right != _canScrollRight) {
      setState(() {
        _canScrollLeft = left;
        _canScrollRight = right;
      });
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
    _scrollCtrl.removeListener(_syncArrowVisibility);
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.itemCount == 0) return const SizedBox.shrink();
    final isAndroid = PlatformCapabilities.isAndroid;

    final hasSeeAll = widget.onSeeAll != null;
    final totalItems = widget.itemCount + (hasSeeAll ? 1 : 0);

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(isAndroid ? 22 : 28, 16, isAndroid ? 22 : 28, 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                widget.title,
                style: TextStyle(
                  fontSize: isAndroid ? 16.5 : 17.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.25,
                  color: AppColors.ink,
                ),
              ),
              if (widget.badgeText != null &&
                  widget.badgeText!.isNotEmpty) ...[
                const SizedBox(width: 12),
                Text(
                  widget.badgeText!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.inkMuted,
                  ),
                ),
              ],
              const Spacer(),
              if (widget.onSeeAll != null)
                ExcludeFocus(
                  child: TvFocusable(
                    onTap: widget.onSeeAll,
                    builder: (context, highlighted, focused) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: focused
                            ? AppColors.surfaceLift
                            : (highlighted
                                ? AppColors.ink.withValues(alpha: 0.06)
                                : Colors.transparent),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: focused
                              ? AppColors.focusRing
                              : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Ver todo',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: (focused || highlighted)
                                  ? AppColors.ink
                                  : AppColors.inkSecondary,
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: (focused || highlighted)
                                ? AppColors.ink
                                : AppColors.inkMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(
          height: widget.height + 16,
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
                    padding: EdgeInsets.symmetric(
                      horizontal: isAndroid ? 22 : 28,
                      vertical: 8,
                    ),
                    itemCount: totalItems,
                    separatorBuilder: (_, _) =>
                        SizedBox(width: isAndroid ? 11 : 12),
                    itemBuilder: (context, index) {
                      if (hasSeeAll && index == widget.itemCount) {
                        return _SeeAllEndCard(
                          shelfTitle: widget.title,
                          onTap: widget.onSeeAll!,
                        );
                      }
                      return widget.itemBuilder(context, index);
                    },
                  ),
                  if (!isAndroid && _hovered && _canScrollLeft)
                    Positioned(
                      left: 8,
                      top: 0,
                      bottom: 16,
                      child: Center(
                        child: _ScrollArrowButton(
                          icon: Icons.chevron_left_rounded,
                          onTap: () => _scrollBy(-widget.itemScrollStep),
                        ),
                      ),
                    ),
                  if (!isAndroid && _hovered && _canScrollRight)
                    Positioned(
                      right: 8,
                      top: 0,
                      bottom: 16,
                      child: Center(
                        child: _ScrollArrowButton(
                          icon: Icons.chevron_right_rounded,
                          onTap: () => _scrollBy(widget.itemScrollStep),
                        ),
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
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: content,
            ),
    );
  }
}

class _SeeAllEndCard extends StatelessWidget {
  final String shelfTitle;
  final VoidCallback onTap;

  const _SeeAllEndCard({
    required this.shelfTitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 132,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: TvFocusable(
              onTap: onTap,
              builder: (context, highlighted, focused) => AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: focused
                      ? AppColors.surfaceLift
                      : (highlighted
                          ? AppColors.surfaceElevated
                          : AppColors.surface),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: highlighted
                        ? Colors.white
                        : AppColors.hairlineStrong,
                    width: highlighted ? 2.2 : 1.0,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: highlighted
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.08),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.arrow_forward_rounded,
                        size: 22,
                        color: highlighted ? Colors.black : AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Ver todo',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: highlighted ? Colors.white : AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'Explorar más',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Matches poster card footer height so card aligns cleanly with posters
          const SizedBox(height: 54),
        ],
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

/// Clean 16:9 "Continue Watching" backdrop card with context menu
/// (right-click or hover `⋮` on Desktop, hold OK or Menu on Fire TV).
class ContinueWatchingCard extends StatefulWidget {
  final VodItem item;
  final VoidCallback onTap;
  final VoidCallback? onPlayFromStart;
  final VoidCallback? onMoreInfo;
  final VoidCallback? onRemove;

  const ContinueWatchingCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onPlayFromStart,
    this.onMoreInfo,
    this.onRemove,
  });

  @override
  State<ContinueWatchingCard> createState() => _ContinueWatchingCardState();
}

class _ContinueWatchingCardState extends State<ContinueWatchingCard> {
  bool _menuOpen = false;
  DateTime? _suppressTapUntil;

  void _handleCardTap() {
    if (_menuOpen) return;
    final until = _suppressTapUntil;
    if (until != null && DateTime.now().isBefore(until)) return;
    widget.onTap();
  }

  Future<void> _openContextMenu([Offset? globalPos]) async {
    if (_menuOpen) return;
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
          const PopupMenuItem<String>(
            value: 'resume',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.play_arrow_rounded, size: 17, color: AppColors.ink),
                SizedBox(width: 10),
                Flexible(
                  child: Text(
                    'Reanudar',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          if (widget.onPlayFromStart != null)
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
    final img = (widget.item.backdropUrl != null &&
            widget.item.backdropUrl!.startsWith('http'))
        ? widget.item.backdropUrl
        : widget.item.posterUrl;
    final rem = widget.item.remainingTimeLabel;
    final isEp = widget.item.contentType == MediaContentType.series;
    final hasOptions = widget.onMoreInfo != null ||
        widget.onRemove != null ||
        widget.onPlayFromStart != null;

    final isAndroid = PlatformCapabilities.isAndroid;

    return RepaintBoundary(
      child: TvFocusable(
        onTap: _handleCardTap,
        onLongPress: hasOptions ? () => _openContextMenu() : null,
        onSecondaryTapPosition:
            hasOptions ? (pos) => _openContextMenu(pos) : null,
        builder: (context, highlighted, focused) {
          final card = Container(
            width: isAndroid ? 248 : 272,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: focused
                    ? AppColors.focusRing
                    : (highlighted
                        ? AppColors.ink.withValues(alpha: 0.45)
                        : Colors.transparent),
                width: focused ? 2.0 : 1.2,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(focused ? 6.5 : 8),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (img != null && img.startsWith('http'))
                    CachedNetworkImage(
                      imageUrl: img,
                      fit: BoxFit.cover,
                      memCacheWidth: isAndroid ? 340 : 480,
                      filterQuality:
                          isAndroid ? FilterQuality.low : FilterQuality.medium,
                      fadeInDuration: isAndroid
                          ? Duration.zero
                          : const Duration(milliseconds: 140),
                      fadeOutDuration: Duration.zero,
                      errorWidget: (_, _, _) => const SizedBox.shrink(),
                    ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.45, 1.0],
                        colors: [
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.25),
                          Colors.black.withValues(alpha: 0.90),
                        ],
                      ),
                    ),
                  ),
                  if (hasOptions && highlighted)
                    Positioned(
                      right: 6,
                      top: 6,
                      child: Tooltip(
                        message: 'Opciones (clic derecho)',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (details) =>
                              _openContextMenu(details.globalPosition),
                          onTap: () {},
                          child: Container(
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.58),
                              shape: BoxShape.circle,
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
                  if (highlighted)
                    Center(
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: const BoxDecoration(
                          color: AppColors.ink,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: AppColors.canvas,
                          size: 24,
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
                          isEp
                              ? (widget.item.seriesName ?? widget.item.cleanTitle)
                              : widget.item.cleanTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                        if (isEp || rem.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              if (isEp) ...[
                                Text(
                                  widget.item.episodeCode,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                    color: AppColors.signalAmber,
                                  ),
                                ),
                                if (rem.isNotEmpty) const SizedBox(width: 10),
                              ],
                              if (rem.isNotEmpty)
                                Text(
                                  rem,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.inkSecondary,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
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
          final card = Container(
            width: isAndroid ? 194 : 210,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: bgColors,
              ),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: focused
                    ? AppColors.focusRing
                    : (highlighted
                        ? AppColors.ink.withValues(alpha: 0.4)
                        : Colors.transparent),
                width: focused ? 2.0 : 1.2,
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
            fontSize: 32,
            fontWeight: FontWeight.w700,
            letterSpacing: 2.2,
            color: Color(0xFFE50914),
          ),
        );
      case 'Prime Video':
        return const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'prime video',
              style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
                color: AppColors.ink,
              ),
            ),
            SizedBox(height: 3),
            SizedBox(
              width: 52,
              height: 2.5,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0xFF00A8E1),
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
                fontSize: 26,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
                fontStyle: FontStyle.italic,
                color: AppColors.ink,
              ),
            ),
            Text(
              '+',
              style: TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.w700,
                color: Color(0xFF56C2F0),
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
                fontSize: 26,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: AppColors.ink,
              ),
            ),
            SizedBox(width: 2),
            Text(
              'max',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w400,
                letterSpacing: -0.4,
                color: Color(0xFFD9C9F2),
              ),
            ),
          ],
        );
      case 'Apple TV+':
        return const Text(
          'Apple TV+',
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.5,
            color: AppColors.ink,
          ),
        );
      case 'Hulu':
        return const Text(
          'hulu',
          style: TextStyle(
            fontSize: 29,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
            color: Color(0xFF1CE783),
          ),
        );
      default:
        return Text(
          name,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
          ),
        );
    }
  }

  List<Color> _platformSurface(String name) {
    switch (name) {
      case 'Netflix':
        return const [Color(0xFF1A1214), Color(0xFF131113)];
      case 'Prime Video':
        return const [Color(0xFF121C29), Color(0xFF10151E)];
      case 'Disney+':
        return const [Color(0xFF12182B), Color(0xFF101420)];
      case 'HBO Max':
        return const [Color(0xFF1C1429), Color(0xFF14111D)];
      case 'Apple TV+':
        return const [Color(0xFF1E2028), Color(0xFF16181F)];
      case 'Hulu':
        return const [Color(0xFF101F1A), Color(0xFF0E1714)];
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
          final card = Container(
            width: isAndroid ? 198 : 216,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: focused
                    ? AppColors.focusRing
                    : (highlighted
                        ? AppColors.ink.withValues(alpha: 0.45)
                        : Colors.transparent),
                width: focused ? 2.0 : 1.2,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(focused ? 8.5 : 10),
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
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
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
          final card = Container(
            width: isAndroid ? 182 : 196,
            decoration: BoxDecoration(
              color: highlighted ? AppColors.surfaceElevated : AppColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: focused
                    ? AppColors.focusRing
                    : (highlighted
                        ? AppColors.ink.withValues(alpha: 0.4)
                        : Colors.transparent),
                width: focused ? 2.0 : 1.2,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(focused ? 8.5 : 10),
              child: Stack(
                children: [
                  Positioned(
                    right: 12,
                    top: -8,
                    child: Text(
                      bigText,
                      style: TextStyle(
                        fontFamily: AppFonts.display,
                        fontSize: 72,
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
                    left: 14,
                    right: 14,
                    bottom: 12,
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
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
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
          final card = Container(
            width: isAndroid ? 198 : 216,
            decoration: BoxDecoration(
              color: highlighted ? AppColors.surfaceElevated : AppColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: focused
                    ? AppColors.focusRing
                    : (highlighted
                        ? AppColors.ink.withValues(alpha: 0.42)
                        : Colors.transparent),
                width: focused ? 2.0 : 1.2,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(focused ? 8.5 : 10),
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
                            fontSize: 14.2,
                            fontWeight: FontWeight.w600,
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
