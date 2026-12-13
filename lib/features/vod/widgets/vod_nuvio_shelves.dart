import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/vod_item.dart';
import '../../../data/services/vod_taxonomy.dart';

/// Reusable horizontal carousel container with Nuvio section header, `>` "See All" button,
/// and hover-revealed left/right arrow controls for effortless mouse scrolling on desktop.
class NuvioHorizontalShelf extends StatefulWidget {
  final String title;
  final String? badgeText;
  final VoidCallback? onSeeAll;
  final double height;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double itemScrollStep;

  const NuvioHorizontalShelf({
    super.key,
    required this.title,
    this.badgeText,
    this.onSeeAll,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    this.itemScrollStep = 560,
  });

  @override
  State<NuvioHorizontalShelf> createState() => _NuvioHorizontalShelfState();
}

class _NuvioHorizontalShelfState extends State<NuvioHorizontalShelf> {
  final ScrollController _scrollCtrl = ScrollController();
  bool _hovered = false;
  bool _canScrollLeft = false;
  bool _canScrollRight = true;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_syncArrowVisibility);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrowVisibility());
  }

  @override
  void didUpdateWidget(covariant NuvioHorizontalShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemCount != widget.itemCount) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrowVisibility());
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
      duration: const Duration(milliseconds: 360),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_syncArrowVisibility);
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.itemCount == 0) return const SizedBox.shrink();

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 22, 32, 12),
            child: Row(
              children: [
                Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    color: Colors.white,
                  ),
                ),
                if (widget.badgeText != null && widget.badgeText!.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8.5,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                    child: Text(
                      widget.badgeText!,
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF9EB0C5),
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                if (widget.onSeeAll != null)
                  TvFocusable(
                    onTap: widget.onSeeAll,
                    builder: (context, highlighted, focused) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: highlighted
                            ? Colors.white.withValues(alpha: 0.16)
                            : Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: focused
                              ? AppColors.accentCyan
                              : Colors.white.withValues(alpha: 0.12),
                          width: focused ? 1.8 : 1,
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Ver todo',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFD6E0EC),
                            ),
                          ),
                          SizedBox(width: 2),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: Colors.white,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            height: widget.height,
            child: Stack(
              children: [
                ListView.separated(
                  controller: _scrollCtrl,
                  scrollDirection: Axis.horizontal,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  itemCount: widget.itemCount,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: widget.itemBuilder,
                ),
                if (_hovered && _canScrollLeft)
                  Positioned(
                    left: 8,
                    top: 0,
                    bottom: 24,
                    child: Center(
                      child: _ScrollArrowButton(
                        icon: Icons.chevron_left_rounded,
                        onTap: () => _scrollBy(-widget.itemScrollStep),
                      ),
                    ),
                  ),
                if (_hovered && _canScrollRight)
                  Positioned(
                    right: 8,
                    top: 0,
                    bottom: 24,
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
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: const Color(0xFF0A0D12).withValues(alpha: 0.84),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.6),
                blurRadius: 12,
              ),
            ],
          ),
          child: Icon(icon, color: Colors.white, size: 24),
        ),
      ),
    );
  }
}

/// Nuvio-style wide 16:9 "Continue Watching" card with remaining time badge & white bottom bar.
class ContinueWatchingCard extends StatefulWidget {
  final VodItem item;
  final VoidCallback onTap;

  const ContinueWatchingCard({
    super.key,
    required this.item,
    required this.onTap,
  });

  @override
  State<ContinueWatchingCard> createState() => _ContinueWatchingCardState();
}

class _ContinueWatchingCardState extends State<ContinueWatchingCard> {
  @override
  Widget build(BuildContext context) {
    final img = (widget.item.backdropUrl != null &&
            widget.item.backdropUrl!.startsWith('http'))
        ? widget.item.backdropUrl
        : widget.item.posterUrl;
    final rem = widget.item.remainingTimeLabel;
    final isEp = widget.item.contentType == MediaContentType.series;

    return TvFocusable(
      onTap: widget.onTap,
      builder: (context, highlighted, focused) => AnimatedScale(
        scale: highlighted ? 1.03 : 1.0,
        duration: const Duration(milliseconds: 160),
        child: Container(
          width: 288,
          decoration: BoxDecoration(
            color: const Color(0xFF141820),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: focused
                  ? AppColors.accentCyan
                  : (highlighted
                      ? Colors.white.withValues(alpha: 0.72)
                      : Colors.white.withValues(alpha: 0.1)),
              width: focused ? 2.2 : (highlighted ? 1.5 : 1),
            ),
          ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (img != null && img.startsWith('http'))
                    CachedNetworkImage(
                      imageUrl: img,
                      fit: BoxFit.cover,
                      memCacheWidth: 520,
                      errorWidget: (_, _, _) => const SizedBox.shrink(),
                    ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.45, 1.0],
                        colors: [
                          Colors.black.withValues(alpha: 0.25),
                          Colors.black.withValues(alpha: 0.18),
                          Colors.black.withValues(alpha: 0.92),
                        ],
                      ),
                    ),
                  ),
                  if (rem.isNotEmpty)
                    Positioned(
                      right: 10,
                      top: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3.5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.15),
                          ),
                        ),
                        child: Text(
                          rem,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  if (highlighted)
                    Center(
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: Color(0xFF0A0D12),
                          size: 28,
                        ),
                      ),
                    ),
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: 14,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isEp)
                          Text(
                            widget.item.episodeCode,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.accentCyan,
                            ),
                          ),
                        Text(
                          isEp
                              ? (widget.item.seriesName ?? widget.item.cleanTitle)
                              : widget.item.cleanTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(
                      value: widget.item.watchProgress.clamp(0.05, 1.0),
                      minHeight: 4,
                      backgroundColor: Colors.white24,
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        Colors.white,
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

/// Branded Streaming Platform Card (Netflix, Prime Video, Disney+, HBO Max, Apple TV+, Hulu...)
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
    final style = _platformVisual(widget.platform);

    return TvFocusable(
      onTap: widget.onTap,
      builder: (context, highlighted, focused) => AnimatedScale(
        scale: highlighted ? 1.035 : 1.0,
        duration: const Duration(milliseconds: 160),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 230,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: style.gradient,
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: focused
                  ? AppColors.accentCyan
                  : (highlighted
                      ? Colors.white.withValues(alpha: 0.72)
                      : style.borderColor),
              width: focused ? 2.2 : (highlighted ? 1.6 : 1),
            ),
            boxShadow: highlighted
                ? [
                    BoxShadow(
                      color: (focused ? AppColors.accentCyan : style.glowColor)
                          .withValues(alpha: 0.35),
                      blurRadius: 22,
                      offset: const Offset(0, 8),
                    ),
                  ]
                : null,
          ),
            child: Stack(
              children: [
                // Subtle top radial highlight
                Positioned(
                  right: -25,
                  top: -25,
                  child: Container(
                    width: 110,
                    height: 110,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: style.glowColor.withValues(alpha: 0.14),
                    ),
                  ),
                ),
                Center(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _buildBrandWordmark(widget.platform),
                  ),
                ),
                Positioned(
                  right: 11,
                  bottom: 9,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.42),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${widget.count}',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: Color(0xFFDDE6F2),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ),
    );
  }

  Widget _buildBrandWordmark(String name) {
    switch (name) {
      case 'Netflix':
        return const Text(
          'NETFLIX',
          style: TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w900,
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
                fontSize: 23,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.6,
                color: Colors.white,
              ),
            ),
            SizedBox(height: 2),
            SizedBox(
              width: 58,
              height: 3.5,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0xFF00A8E1),
                  borderRadius: BorderRadius.all(Radius.circular(4)),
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
                fontSize: 29,
                fontWeight: FontWeight.w900,
                letterSpacing: -0.4,
                fontStyle: FontStyle.italic,
                color: Colors.white,
              ),
            ),
            Text(
              '+',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w800,
                color: Color(0xFF3FD2FF),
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
                fontSize: 28,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.4,
                color: Colors.white,
              ),
            ),
            SizedBox(width: 2),
            Text(
              'max',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w400,
                letterSpacing: -0.5,
                color: Color(0xFFE8D8FF),
              ),
            ),
          ],
        );
      case 'Apple TV+':
        return const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.tv_rounded, color: Colors.white, size: 22),
            SizedBox(width: 6),
            Text(
              'Apple TV+',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
                color: Colors.white,
              ),
            ),
          ],
        );
      case 'Hulu':
        return const Text(
          'hulu',
          style: TextStyle(
            fontSize: 32,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.6,
            color: Color(0xFF1CE783),
          ),
        );
      default:
        return Text(
          name,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        );
    }
  }

  _PlatformStyle _platformVisual(String name) {
    switch (name) {
      case 'Netflix':
        return const _PlatformStyle(
          gradient: [Color(0xFF0A0A0C), Color(0xFF1A070A), Color(0xFF080809)],
          borderColor: Color(0x33E50914),
          glowColor: Color(0xFFE50914),
        );
      case 'Prime Video':
        return const _PlatformStyle(
          gradient: [Color(0xFF081B38), Color(0xFF104088), Color(0xFF061630)],
          borderColor: Color(0x4400A8E1),
          glowColor: Color(0xFF00A8E1),
        );
      case 'Disney+':
        return const _PlatformStyle(
          gradient: [Color(0xFF060E2C), Color(0xFF11317A), Color(0xFF081642)],
          borderColor: Color(0x443FD2FF),
          glowColor: Color(0xFF3FD2FF),
        );
      case 'HBO Max':
        return const _PlatformStyle(
          gradient: [Color(0xFF1C093A), Color(0xFF5418A3), Color(0xFF2B0C5E)],
          borderColor: Color(0x449A5BFF),
          glowColor: Color(0xFF9A5BFF),
        );
      case 'Apple TV+':
        return const _PlatformStyle(
          gradient: [Color(0xFF2A2E42), Color(0xFF474E6B), Color(0xFF1D2030)],
          borderColor: Color(0x44C8D4F0),
          glowColor: Color(0xFFB5C4E8),
        );
      case 'Hulu':
        return const _PlatformStyle(
          gradient: [Color(0xFF051A13), Color(0xFF0D442C), Color(0xFF051811)],
          borderColor: Color(0x441CE783),
          glowColor: Color(0xFF1CE783),
        );
      default:
        return const _PlatformStyle(
          gradient: [Color(0xFF121C2E), Color(0xFF1E304F), Color(0xFF0E1624)],
          borderColor: Color(0x3338BDF8),
          glowColor: AppColors.accentCyan,
        );
    }
  }
}

class _PlatformStyle {
  final List<Color> gradient;
  final Color borderColor;
  final Color glowColor;
  const _PlatformStyle({
    required this.gradient,
    required this.borderColor,
    required this.glowColor,
  });
}

/// Wide cinema Genre card merging ALL streaming platforms (matching Nuvio's Genres row).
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

  List<Color> _genrePalette(String genre) {
    switch (genre) {
      case 'Acción':
        return const [Color(0xFF2D1418), Color(0xFF6B1E28)];
      case 'Comedia':
        return const [Color(0xFF33220A), Color(0xFF7D4E10)];
      case 'Drama':
        return const [Color(0xFF1B1F2B), Color(0xFF3D475E)];
      case 'Ciencia Ficción':
        return const [Color(0xFF0A2438), Color(0xFF145A80)];
      case 'Thriller':
        return const [Color(0xFF17132B), Color(0xFF3E296B)];
      case 'Terror':
        return const [Color(0xFF24090D), Color(0xFF5A111A)];
      case 'Animación':
        return const [Color(0xFF122C2A), Color(0xFF1E6E64)];
      case 'Documentales':
        return const [Color(0xFF102819), Color(0xFF215E38)];
      case 'Romance':
        return const [Color(0xFF331126), Color(0xFF752254)];
      case 'Infantil':
        return const [Color(0xFF112642), Color(0xFF245EA6)];
      default:
        return const [Color(0xFF162032), Color(0xFF283A57)];
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = _genrePalette(widget.card.genre);
    final img = widget.card.previewImageUrl;

    return TvFocusable(
      onTap: widget.onTap,
      builder: (context, highlighted, focused) => AnimatedScale(
        scale: highlighted ? 1.035 : 1.0,
        duration: const Duration(milliseconds: 160),
        child: Container(
          width: 238,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: palette,
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: focused
                  ? AppColors.accentCyan
                  : (highlighted
                      ? Colors.white.withValues(alpha: 0.78)
                      : Colors.white.withValues(alpha: 0.12)),
              width: focused ? 2.2 : (highlighted ? 1.6 : 1),
            ),
          ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (img != null && img.startsWith('http'))
                    Opacity(
                      opacity: 0.65,
                      child: CachedNetworkImage(
                        imageUrl: img,
                        fit: BoxFit.cover,
                        alignment: const Alignment(0, -0.3),
                        memCacheWidth: 420,
                        errorWidget: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topRight,
                        end: Alignment.bottomLeft,
                        colors: [
                          palette[1].withValues(alpha: 0.22),
                          Colors.black.withValues(alpha: 0.55),
                          Colors.black.withValues(alpha: 0.88),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    right: 54,
                    bottom: 14,
                    child: Text(
                      widget.card.genre.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.1,
                        color: Colors.white,
                        shadows: [Shadow(color: Colors.black, blurRadius: 10)],
                      ),
                    ),
                  ),
                  Positioned(
                    right: 12,
                    bottom: 13,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7.5,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.62),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${widget.card.count}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                          color: Color(0xFFD5E1F0),
                        ),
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

/// Editorial kinetic typography Decade card (`20s`, `10s`, `00s`, `90s`, `80s`, `<80`)
/// matching Nuvio's Decades shelf!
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

  (String bigText, List<Color> gradient, Color numColor) _decadeStyle(String id) {
    switch (id) {
      case '20s':
        return (
          '20s',
          const [Color(0xFF421C09), Color(0xFF9C4711), Color(0xFF2B1206)],
          const Color(0xFFFFB469),
        );
      case '10s':
        return (
          '10s',
          const [Color(0xFF0A2A42), Color(0xFF1F6A96), Color(0xFF071B2C)],
          const Color(0xFF9DE3FF),
        );
      case '00s':
        return (
          '00s',
          const [Color(0xFF181B22), Color(0xFF3E4654), Color(0xFF101318)],
          const Color(0xFFD6DEE8),
        );
      case '90s':
        return (
          '90s',
          const [Color(0xFF1B2B0D), Color(0xFF536E1E), Color(0xFF111C09)],
          const Color(0xFFD2F084),
        );
      case '80s':
        return (
          '80s',
          const [Color(0xFF160E3B), Color(0xFF3B248F), Color(0xFF0D0824)],
          const Color(0xFFB59DFF),
        );
      default:
        return (
          '<80',
          const [Color(0xFF2C1D12), Color(0xFF6B472B), Color(0xFF1A110A)],
          const Color(0xFFF0CDA8),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final (bigText, gradient, numColor) = _decadeStyle(widget.decadeId);

    return TvFocusable(
      onTap: widget.onTap,
      builder: (context, highlighted, focused) => AnimatedScale(
        scale: highlighted ? 1.035 : 1.0,
        duration: const Duration(milliseconds: 160),
        child: Container(
          width: 214,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: gradient,
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: focused
                  ? AppColors.accentCyan
                  : (highlighted
                      ? Colors.white.withValues(alpha: 0.78)
                      : Colors.white.withValues(alpha: 0.14)),
              width: focused ? 2.2 : (highlighted ? 1.6 : 1),
            ),
          ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Center(
                      child: Text(
                        bigText,
                        style: TextStyle(
                          fontSize: 78,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -3.5,
                          height: 0.9,
                          color: numColor.withValues(alpha: 0.34),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 14,
                    bottom: 12,
                    child: Text(
                      widget.label,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        shadows: [Shadow(color: Colors.black, blurRadius: 8)],
                      ),
                    ),
                  ),
                  Positioned(
                    right: 12,
                    bottom: 11,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7.5,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.52),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${widget.count}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                          color: Colors.white,
                        ),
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
