import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/platform_capabilities.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/services/media_metadata_service.dart';

/// Clean unboxed cinema rating (`★ 8.7`) used in OSD and search.
class RatingBadge extends StatelessWidget {
  final double? rating;
  final String? source;
  final bool loading;
  final bool large;

  const RatingBadge({
    super.key,
    required this.rating,
    this.source,
    this.loading = false,
    this.large = false,
  });

  @override
  Widget build(BuildContext context) {
    if (rating == null && !loading) return const SizedBox.shrink();

    final score = rating;
    final starColor = score == null
        ? AppColors.inkMuted
        : score >= 7.5
            ? AppColors.signalAmber
            : AppColors.inkSecondary;

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(
          Icons.star_rounded,
          size: large ? 17 : 13.5,
          color: starColor,
        ),
        const SizedBox(width: 4),
        Text(
          score != null ? score.toStringAsFixed(1) : '…',
          style: TextStyle(
            fontSize: large ? 15 : 12,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: score != null ? AppColors.ink : AppColors.inkMuted,
          ),
        ),
        if (large && score != null) ...[
          const Text(
            ' / 10',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.inkMuted,
            ),
          ),
          if (source != null && source!.isNotEmpty) ...[
            const SizedBox(width: 8),
            Text(
              source!,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: AppColors.inkSecondary,
              ),
            ),
          ],
        ],
      ],
    );
  }
}

/// Pure typographic multi-source rating strip (composite + IMDb + Letterboxd + TMDB).
/// Zero nested boxes, zero borders, zero all-caps labels.
class MultiSourceRatingBreakdown extends StatelessWidget {
  final double? compositeRating;
  final double? imdbRating;
  final double? letterboxdRating5;
  final double? tmdbRating;
  final int voteCount;
  final bool loading;
  final bool compact;
  final WrapAlignment alignment;

  const MultiSourceRatingBreakdown({
    super.key,
    required this.compositeRating,
    this.imdbRating,
    this.letterboxdRating5,
    this.tmdbRating,
    this.voteCount = 0,
    this.loading = false,
    this.compact = false,
    this.alignment = WrapAlignment.start,
  });

  static String formatVotes(int votes) {
    if (votes >= 1000000) {
      return '${(votes / 1000000).toStringAsFixed(1)}M';
    }
    if (votes >= 1000) {
      return '${(votes / 1000).round()}K';
    }
    return '$votes';
  }

  @override
  Widget build(BuildContext context) {
    final unifiedScore = compositeRating ??
        imdbRating ??
        tmdbRating ??
        (letterboxdRating5 != null ? letterboxdRating5! * 2.0 : null);
    if (unifiedScore == null && !loading) return const SizedBox.shrink();

    return Wrap(
      alignment: alignment,
      spacing: compact ? 10 : 12,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (unifiedScore != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Icon(
                Icons.star_rounded,
                size: compact ? 15 : 17,
                color: AppColors.signalAmber,
              ),
              const SizedBox(width: 4),
              Text(
                unifiedScore.toStringAsFixed(1),
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: compact ? 14 : 16,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: AppColors.ink,
                ),
              ),
              if (!compact)
                const Text(
                  ' / 10',
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: AppColors.inkMuted,
                  ),
                ),
            ],
          ),
        if (loading && unifiedScore == null)
          const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  color: AppColors.inkMuted,
                ),
              ),
              SizedBox(width: 6),
              Text(
                'Cargando nota...',
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 11.5,
                  color: AppColors.inkMuted,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// Borderless cinema poster card:
/// Zero resting borders, zero hanging top ribbon pills;
/// crisp alabaster focus ring for D-Pad/hover, unboxed editorial rank & rating.
class VodPosterCard extends StatefulWidget {
  final String title;
  final String? logoUrl;
  final String? posterUrl;
  final String? backdropUrl;
  final String? plot;
  final String? genres;
  final int? year;
  final double? rating;
  final bool metadataFetched;
  final String? topCenterPill;
  final int? rankNumber;
  final String? subtitleExtra;
  final double watchProgress;
  final bool isFavorite;
  final double? collapsedWidth;
  final double? expandedWidth;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;
  final VoidCallback? onNeedMetadata;

  const VodPosterCard({
    super.key,
    required this.title,
    this.logoUrl,
    required this.posterUrl,
    this.backdropUrl,
    this.plot,
    this.genres,
    required this.year,
    required this.rating,
    required this.metadataFetched,
    this.topCenterPill,
    this.rankNumber,
    this.subtitleExtra,
    this.watchProgress = 0.0,
    required this.isFavorite,
    this.collapsedWidth,
    this.expandedWidth,
    required this.onTap,
    required this.onToggleFavorite,
    this.onNeedMetadata,
  });

  @override
  State<VodPosterCard> createState() => _VodPosterCardState();
}

class _VodPosterCardState extends State<VodPosterCard> {
  static const Duration _expandDwellDelay = Duration(milliseconds: 3000);
  bool _requestedMeta = false;
  bool _isActive = false;
  bool _dwellExpanded = false;
  bool _collapseImmediately = false;
  bool _suppressHoverUntilExit = false;
  Timer? _dwellTimer;

  @override
  void initState() {
    super.initState();
    // On Android / Fire TV, defer per-card network enrichment until focused
    // so rapid scrolling never spawns dozens of HTTP/SQLite tasks at once.
    if (!PlatformCapabilities.isAndroid) {
      _triggerLazyEnrichment();
    }
  }

  @override
  void didUpdateWidget(covariant VodPosterCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.title != widget.title) {
      _requestedMeta = false;
      _cancelDwell(resetExpanded: true);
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
    if (!_requestedMeta &&
        !widget.metadataFetched &&
        widget.onNeedMetadata != null) {
      _requestedMeta = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onNeedMetadata!();
      });
    }
  }

  void _syncActiveState(bool active, {required bool isKeyboardFocus}) {
    if (active == _isActive) return;
    _isActive = active;
    if (active) {
      _collapseImmediately = false;
      _dwellTimer?.cancel();
      _dwellTimer = Timer(_expandDwellDelay, () {
        if (!mounted || !_isActive) return;
        _triggerLazyEnrichment();
        setState(() => _dwellExpanded = true);
        if (isKeyboardFocus) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_dwellExpanded) return;
            Scrollable.ensureVisible(
              context,
              alignment: 0.45,
              duration: AppMotion.duration(
                context,
                const Duration(milliseconds: 240),
              ),
              curve: Curves.easeOutCubic,
            );
          });
        }
      });
    } else {
      _cancelDwell(resetExpanded: true);
    }
  }

  void _handleFocusChange(bool focused) {
    if (focused) {
      _suppressHoverUntilExit = false;
      _collapseImmediately = false;
      _syncActiveState(true, isKeyboardFocus: true);
      return;
    }
    _isActive = false;
    _suppressHoverUntilExit = true;
    _collapseImmediately = true;
    _cancelDwell(resetExpanded: true);
  }

  void _cancelDwell({required bool resetExpanded}) {
    _dwellTimer?.cancel();
    _dwellTimer = null;
    if (resetExpanded && _dwellExpanded && mounted) {
      setState(() => _dwellExpanded = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = PlatformCapabilities.isAndroid;
    final canMorphWidth =
        widget.collapsedWidth != null && widget.expandedWidth != null;

    return RepaintBoundary(
      child: TvFocusable(
        onFocusChange: _handleFocusChange,
        onTap: () {
          _cancelDwell(resetExpanded: true);
          widget.onTap();
        },
        builder: (context, highlighted, focused) {
          if (!highlighted && !focused && _suppressHoverUntilExit) {
            _suppressHoverUntilExit = false;
          }
          final effectiveHover = highlighted && !_suppressHoverUntilExit;
          final active = focused || effectiveHover;
          if (isAndroid && focused) {
            _triggerLazyEnrichment();
          }
          if (active != _isActive) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                _syncActiveState(active, isKeyboardFocus: focused);
              }
            });
          }

          final isExpanded = _dwellExpanded && active;
          final showWideShowcase = isExpanded && canMorphWidth;
          final hasBackdrop = widget.backdropUrl != null &&
              widget.backdropUrl!.startsWith('http');
          final hasLogo =
              widget.logoUrl != null && widget.logoUrl!.startsWith('http');
          final posterCacheW = isAndroid ? 220 : 320;
          final backdropCacheW = isAndroid ? 480 : 680;
          final collapsedW = widget.collapsedWidth;
          final expandedW = widget.expandedWidth ??
              ((collapsedW ?? 196.0) * 2.02).clamp(340.0, 412.0);

          if (!canMorphWidth) {
            final box = AnimatedContainer(
              duration: AppMotion.duration(
                context,
                const Duration(milliseconds: 220),
              ),
              curve: Curves.easeOutCubic,
              width: collapsedW,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: active
                      ? Colors.white.withValues(alpha: 0.92)
                      : Colors.white.withValues(alpha: 0.06),
                  width: active ? 2.0 : 1.0,
                ),
                boxShadow: (!isAndroid && active)
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.56),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ]
                    : null,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8.5),
                child: _buildPurePoster(
                  active: active,
                  showInlineOverlay: isExpanded,
                  posterCacheW: posterCacheW,
                  isAndroid: isAndroid,
                ),
              ),
            );
            if (isAndroid) return box;
            return AnimatedScale(
              scale: active ? 1.03 : 1.0,
              duration: AppMotion.duration(
                context,
                const Duration(milliseconds: 180),
              ),
              curve: Curves.easeOutCubic,
              child: box,
            );
          }

          return TweenAnimationBuilder<double>(
            tween: Tween<double>(end: showWideShowcase ? 1.0 : 0.0),
            duration: (!showWideShowcase && _collapseImmediately)
                ? Duration.zero
                : AppMotion.duration(
                    context,
                    Duration(milliseconds: showWideShowcase ? 420 : 220),
                  ),
            curve: showWideShowcase
                ? Curves.easeOutQuart
                : Curves.easeInOutCubic,
            builder: (context, t, _) {
              final curWidth = lerpDouble(collapsedW!, expandedW, t)!;
              final outerRadius = lerpDouble(10.0, 14.0, t)!;
              final innerRadius = (outerRadius - 1.5).clamp(4.0, 14.0);
              final posterOpacity = (1.0 - t * 1.45).clamp(0.0, 1.0);
              final showcaseOpacity = ((t - 0.15) / 0.85).clamp(0.0, 1.0);
              final infoOpacity = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
              final hoverScale =
                  (!isAndroid && active) ? (1.0 + 0.028 * (1.0 - t)) : 1.0;

              final card = Container(
                width: curWidth,
                decoration: BoxDecoration(
                  color: Color.lerp(
                    AppColors.surface,
                    AppColors.surfaceElevated,
                    t,
                  ),
                  borderRadius: BorderRadius.circular(outerRadius),
                  border: Border.all(
                    color: active
                        ? Colors.white.withValues(alpha: lerpDouble(0.92, 0.82, t)!)
                        : Colors.white.withValues(alpha: 0.06),
                    width: active ? 2.0 : 1.0,
                  ),
                  boxShadow: (!isAndroid && (active || t > 0.02))
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: lerpDouble(0.54, 0.74, t)!,
                            ),
                            blurRadius: lerpDouble(18.0, 30.0, t)!,
                            offset: Offset(0, lerpDouble(8.0, 14.0, t)!),
                          ),
                        ]
                      : null,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(innerRadius),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Layer 1: Pure poster (fades out smoothly during expansion)
                      if (posterOpacity > 0.01)
                        Opacity(
                          opacity: posterOpacity,
                          child: _buildPurePoster(
                            active: active,
                            showInlineOverlay: false,
                            posterCacheW: posterCacheW,
                            isAndroid: isAndroid,
                          ),
                        ),

                      // Layer 2: Widescreen backdrop + metadata (rendered at full expanded
                      // width inside Fitted/OverflowBox so text NEVER squishes/reflows mid-animation)
                      if (showcaseOpacity > 0.01)
                        Opacity(
                          opacity: showcaseOpacity,
                          child: OverflowBox(
                            alignment: Alignment.topLeft,
                            minWidth: expandedW - 4,
                            maxWidth: expandedW - 4,
                            child: _buildExpandedShowcase(
                              hasBackdrop: hasBackdrop,
                              hasLogo: hasLogo,
                              backdropCacheW: backdropCacheW,
                              isAndroid: isAndroid,
                              infoRevealT: infoOpacity,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );

              if (isAndroid) return card;
              return Transform.scale(scale: hoverScale, child: card);
            },
          );
        },
      ),
    );
  }

  Widget _buildPurePoster({
    required bool active,
    required bool showInlineOverlay,
    required int posterCacheW,
    required bool isAndroid,
  }) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (widget.posterUrl != null && widget.posterUrl!.startsWith('http'))
          CachedNetworkImage(
            imageUrl: widget.posterUrl!,
            fit: BoxFit.cover,
            alignment: Alignment.center,
            memCacheWidth: posterCacheW,
            maxWidthDiskCache: posterCacheW,
            filterQuality: isAndroid ? FilterQuality.low : FilterQuality.medium,
            fadeInDuration: isAndroid
                ? Duration.zero
                : const Duration(milliseconds: 140),
            fadeOutDuration: Duration.zero,
            placeholder: (_, _) => _PosterFallback(title: widget.title),
            errorWidget: (_, _, _) => _PosterFallback(title: widget.title),
          )
        else
          _PosterFallback(title: widget.title),

        // Subtle favorite button only on hover/focus or if saved
        if (active || widget.isFavorite)
          Positioned(
            right: 7,
            top: 7,
            child: GestureDetector(
              onTap: widget.onToggleFavorite,
              child: Container(
                padding: const EdgeInsets.all(5),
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
                  color: widget.isFavorite ? AppColors.onAirRed : AppColors.ink,
                ),
              ),
            ),
          ),

        // In fixed-width Explorer grid, smoothly slide info inside the card on dwell
        if (showInlineOverlay)
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.0, 0.30, 0.65, 1.0],
                  colors: [
                    Colors.transparent,
                    AppColors.canvas.withValues(alpha: 0.45),
                    AppColors.canvas.withValues(alpha: 0.90),
                    AppColors.canvas.withValues(alpha: 0.97),
                  ],
                ),
              ),
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(11, 10, 11, 11),
                  child: _CardMetadataFooter(
                    title: widget.title,
                    showTitle: true,
                    year: widget.year,
                    rating: widget.rating,
                    genres: widget.genres,
                    subtitleExtra: widget.subtitleExtra,
                    extraTag: widget.topCenterPill,
                    plot: widget.plot,
                    maxPlotLines: 2,
                    compact: true,
                  ),
                ),
              ),
            ),
          ),

        if (widget.watchProgress > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: LinearProgressIndicator(
              value: widget.watchProgress,
              minHeight: 3,
              backgroundColor: Colors.white24,
              valueColor: const AlwaysStoppedAnimation<Color>(AppColors.ink),
            ),
          ),
      ],
    );
  }

  Widget _buildExpandedShowcase({
    required bool hasBackdrop,
    required bool hasLogo,
    required int backdropCacheW,
    required bool isAndroid,
    double infoRevealT = 1.0,
  }) {
    final artUrl = hasBackdrop ? widget.backdropUrl : widget.posterUrl;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top cinema backdrop (melts seamlessly into AppColors.surfaceElevated)
        Expanded(
          flex: 11,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (artUrl != null && artUrl.startsWith('http'))
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  bottom: 2,
                  child: CachedNetworkImage(
                    imageUrl: artUrl,
                    fit: BoxFit.cover,
                    alignment: const Alignment(0, -0.35),
                    memCacheWidth: backdropCacheW,
                    filterQuality:
                        isAndroid ? FilterQuality.low : FilterQuality.medium,
                    fadeInDuration: Duration.zero,
                    fadeOutDuration: Duration.zero,
                    placeholder: (_, _) =>
                        const ColoredBox(color: AppColors.surfaceElevated),
                    errorWidget: (_, _, _) =>
                        const ColoredBox(color: AppColors.surfaceElevated),
                  ),
                )
              else
                const ColoredBox(color: AppColors.surfaceElevated),

              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.42, 0.84, 1.0],
                    colors: [
                      Colors.black.withValues(alpha: 0.12),
                      Colors.transparent,
                      AppColors.surfaceElevated.withValues(alpha: 0.90),
                      AppColors.surfaceElevated,
                    ],
                  ),
                ),
              ),

              // Favorite button top-right
              Positioned(
                right: 10,
                top: 10,
                child: GestureDetector(
                  onTap: widget.onToggleFavorite,
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.56),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.18),
                      ),
                    ),
                    child: Icon(
                      widget.isFavorite
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      size: 15,
                      color:
                          widget.isFavorite ? AppColors.onAirRed : AppColors.ink,
                    ),
                  ),
                ),
              ),

              if (hasLogo)
                Positioned(
                  left: 14,
                  right: 52,
                  bottom: 6,
                  child: Opacity(
                    opacity: infoRevealT,
                    child: Transform.translate(
                      offset: Offset(0, (1.0 - infoRevealT) * 6),
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxHeight: 40,
                            maxWidth: 230,
                          ),
                          child: CachedNetworkImage(
                            imageUrl: widget.logoUrl!,
                            fit: BoxFit.contain,
                            alignment: Alignment.bottomLeft,
                            memCacheHeight: 110,
                            fadeInDuration: Duration.zero,
                            fadeOutDuration: Duration.zero,
                            placeholder: (_, _) => const SizedBox.shrink(),
                            errorWidget: (_, _, _) => const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),

        // Bottom info area (bounded via Expanded so RenderFlex overflow is impossible)
        Expanded(
          flex: 9,
          child: Opacity(
            opacity: infoRevealT,
            child: Transform.translate(
              offset: Offset(0, (1.0 - infoRevealT) * 8),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
                child: ClipRect(
                  child: _CardMetadataFooter(
                    title: widget.title,
                    showTitle: !hasLogo,
                    year: widget.year,
                    rating: widget.rating,
                    genres: widget.genres,
                    subtitleExtra: widget.subtitleExtra,
                    extraTag: widget.topCenterPill,
                    plot: widget.plot,
                    maxPlotLines: hasLogo ? 3 : 2,
                    compact: false,
                  ),
                ),
              ),
            ),
          ),
        ),

        if (widget.watchProgress > 0)
          LinearProgressIndicator(
            value: widget.watchProgress,
            minHeight: 3,
            backgroundColor: Colors.white12,
            valueColor: const AlwaysStoppedAnimation<Color>(AppColors.ink),
          ),
      ],
    );
  }
}

/// Reusable editorial metadata block displayed inside an expanded poster or
/// landscape card (never as a separate floating bubble).
class _CardMetadataFooter extends StatelessWidget {
  final String title;
  final bool showTitle;
  final int? year;
  final double? rating;
  final String? genres;
  final String? subtitleExtra;
  final String? extraTag;
  final String? plot;
  final int maxPlotLines;
  final bool compact;

  const _CardMetadataFooter({
    required this.title,
    required this.showTitle,
    this.year,
    this.rating,
    this.genres,
    this.subtitleExtra,
    this.extraTag,
    this.plot,
    this.maxPlotLines = 2,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final localizedGenres = MediaMetadataService.localizeGenresToSpanish(genres);
    final cleanGenres = (localizedGenres != null && localizedGenres.trim().isNotEmpty)
        ? localizedGenres
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .take(3)
            .join(', ')
        : null;
    final cleanPlot = plot?.trim();
    final cleanTag = extraTag?.trim();
    final cleanPlatform = subtitleExtra?.trim();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showTitle) ...[
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: compact ? 13 : 15,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
              color: AppColors.ink,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 5),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (rating != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.star_rounded,
                    size: 13,
                    color: AppColors.signalAmber,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    rating!.toStringAsFixed(1),
                    style: const TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: AppColors.ink,
                    ),
                  ),
                ],
              ),
            if (year != null)
              Text(
                '$year',
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  fontFeatures: [FontFeature.tabularFigures()],
                  color: AppColors.inkSecondary,
                ),
              ),
            if (cleanTag != null && cleanTag.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(AppRadii.xs),
                ),
                child: Text(
                  cleanTag,
                  style: const TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: AppColors.ink,
                  ),
                ),
              ),
            if (!compact && cleanPlatform != null && cleanPlatform.isNotEmpty)
              Text(
                cleanPlatform,
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: AppColors.inkSecondary,
                ),
              ),
          ],
        ),
        if (cleanGenres != null) ...[
          const SizedBox(height: 4),
          Text(
            cleanGenres,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: AppColors.inkMuted,
            ),
          ),
        ],
        if (cleanPlot != null && cleanPlot.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(
            cleanPlot,
            maxLines: maxPlotLines,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 12,
              height: 1.35,
              color: AppColors.inkSecondary,
            ),
          ),
        ],
      ],
    );
  }
}

/// Public wrapper so [LandscapeShowcaseCard] and [VodSimilarPoster] can share
/// the exact same inline metadata typography without floating overlays.
class VodInlineMetadataFooter extends StatelessWidget {
  final String title;
  final bool showTitle;
  final int? year;
  final double? rating;
  final String? genres;
  final String? subtitleExtra;
  final String? extraTag;
  final String? plot;
  final int maxPlotLines;
  final bool compact;

  const VodInlineMetadataFooter({
    super.key,
    required this.title,
    required this.showTitle,
    this.year,
    this.rating,
    this.genres,
    this.subtitleExtra,
    this.extraTag,
    this.plot,
    this.maxPlotLines = 2,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return _CardMetadataFooter(
      title: title,
      showTitle: showTitle,
      year: year,
      rating: rating,
      genres: genres,
      subtitleExtra: subtitleExtra,
      extraTag: extraTag,
      plot: plot,
      maxPlotLines: maxPlotLines,
      compact: compact,
    );
  }
}

class _PosterFallback extends StatelessWidget {
  final String title;
  const _PosterFallback({required this.title});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.surface,
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.movie_creation_outlined,
            size: 26,
            color: AppColors.ink.withValues(alpha: 0.16),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: AppColors.inkSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
