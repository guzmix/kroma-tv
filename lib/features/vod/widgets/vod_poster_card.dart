import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/platform_capabilities.dart';
import '../../../core/widgets/tv_focusable.dart';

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

  const MultiSourceRatingBreakdown({
    super.key,
    required this.compositeRating,
    this.imdbRating,
    this.letterboxdRating5,
    this.tmdbRating,
    this.voteCount = 0,
    this.loading = false,
    this.compact = false,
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
    final hasAny = compositeRating != null ||
        imdbRating != null ||
        letterboxdRating5 != null ||
        tmdbRating != null;
    if (!hasAny && !loading) return const SizedBox.shrink();

    final score = compositeRating;

    return Wrap(
      spacing: compact ? 14 : 18,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (score != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.star_rounded,
                size: compact ? 15 : 17,
                color: AppColors.signalAmber,
              ),
              const SizedBox(width: 4),
              Text(
                score.toStringAsFixed(1),
                style: TextStyle(
                  fontSize: compact ? 14 : 16,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: AppColors.ink,
                ),
              ),
            ],
          ),

        if (imdbRating != null && imdbRating! > 0)
          _InlineSourceScore(
            label: 'IMDb',
            labelColor: const Color(0xFFD9B23B),
            value: imdbRating!.toStringAsFixed(1),
            compact: compact,
          ),

        if (letterboxdRating5 != null && letterboxdRating5! > 0)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _LetterboxdDots(),
              const SizedBox(width: 6),
              Text(
                '${letterboxdRating5!.toStringAsFixed(1)}/5',
                style: TextStyle(
                  fontSize: compact ? 12 : 13,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: AppColors.ink,
                ),
              ),
              if (voteCount > 0) ...[
                const SizedBox(width: 4),
                Text(
                  '(${formatVotes(voteCount)})',
                  style: TextStyle(
                    fontSize: compact ? 11 : 11.5,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: AppColors.inkMuted,
                  ),
                ),
              ],
            ],
          ),

        if (tmdbRating != null && tmdbRating! > 0 && !compact)
          _InlineSourceScore(
            label: 'TMDB',
            labelColor: AppColors.inkMuted,
            value: tmdbRating!.toStringAsFixed(1),
            compact: compact,
          ),

        if (loading && imdbRating == null && letterboxdRating5 == null)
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
                'Cargando notas...',
                style: TextStyle(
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

class _InlineSourceScore extends StatelessWidget {
  final String label;
  final Color labelColor;
  final String value;
  final bool compact;

  const _InlineSourceScore({
    required this.label,
    required this.labelColor,
    required this.value,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: compact ? 11 : 11.5,
            fontWeight: FontWeight.w700,
            color: labelColor,
          ),
        ),
        const SizedBox(width: 5),
        Text(
          value,
          style: TextStyle(
            fontSize: compact ? 12 : 13,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: AppColors.ink,
          ),
        ),
      ],
    );
  }
}

class _LetterboxdDots extends StatelessWidget {
  const _LetterboxdDots();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 5.5,
          height: 5.5,
          decoration: const BoxDecoration(
            color: Color(0xFFFF8000),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 2),
        Container(
          width: 5.5,
          height: 5.5,
          decoration: const BoxDecoration(
            color: Color(0xFF00E054),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 2),
        Container(
          width: 5.5,
          height: 5.5,
          decoration: const BoxDecoration(
            color: Color(0xFF40BCF4),
            shape: BoxShape.circle,
          ),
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
  final String? posterUrl;
  final int? year;
  final double? rating;
  final bool metadataFetched;
  final String? topCenterPill;
  final int? rankNumber;
  final String? subtitleExtra;
  final double watchProgress;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;
  final VoidCallback? onNeedMetadata;

  const VodPosterCard({
    super.key,
    required this.title,
    required this.posterUrl,
    required this.year,
    required this.rating,
    required this.metadataFetched,
    this.topCenterPill,
    this.rankNumber,
    this.subtitleExtra,
    this.watchProgress = 0.0,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
    this.onNeedMetadata,
  });

  @override
  State<VodPosterCard> createState() => _VodPosterCardState();
}

class _VodPosterCardState extends State<VodPosterCard> {
  bool _requestedMeta = false;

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
      if (!PlatformCapabilities.isAndroid) {
        _triggerLazyEnrichment();
      }
    }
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

  @override
  Widget build(BuildContext context) {
    final score = widget.rating;
    final hasRank = widget.rankNumber != null;
    final isAndroid = PlatformCapabilities.isAndroid;

    return RepaintBoundary(
      child: TvFocusable(
        onTap: widget.onTap,
        builder: (context, highlighted, focused) {
          if (isAndroid && focused) {
            _triggerLazyEnrichment();
          }

          final cardContent = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: focused
                          ? AppColors.focusRing
                          : (highlighted
                              ? AppColors.ink.withValues(alpha: 0.45)
                              : Colors.transparent),
                      width: focused ? 2.0 : 1.2,
                    ),
                    boxShadow: (!isAndroid && highlighted)
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.48),
                              blurRadius: 14,
                              offset: const Offset(0, 6),
                            ),
                          ]
                        : null,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(focused ? 5.5 : 7),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (widget.posterUrl != null &&
                            widget.posterUrl!.startsWith('http'))
                          CachedNetworkImage(
                            imageUrl: widget.posterUrl!,
                            fit: BoxFit.cover,
                            memCacheWidth: isAndroid ? 200 : 300,
                            filterQuality: isAndroid
                                ? FilterQuality.low
                                : FilterQuality.medium,
                            fadeInDuration: isAndroid
                                ? Duration.zero
                                : const Duration(milliseconds: 140),
                            fadeOutDuration: Duration.zero,
                            placeholder: (_, _) =>
                                _PosterFallback(title: widget.title),
                            errorWidget: (_, _, _) =>
                                _PosterFallback(title: widget.title),
                          )
                        else
                          _PosterFallback(title: widget.title),

                        // Subtle bottom vignette for unboxed rating & rank legibility
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: const [0.0, 0.60, 1.0],
                                colors: [
                                  Colors.transparent,
                                  Colors.transparent,
                                  Colors.black.withValues(alpha: 0.86),
                                ],
                              ),
                            ),
                          ),
                        ),

                        // Subtle favorite button only on hover/focus or if saved
                        if (highlighted || widget.isFavorite)
                          Positioned(
                            right: 5,
                            top: 5,
                            child: GestureDetector(
                              onTap: widget.onToggleFavorite,
                              child: Container(
                                padding: const EdgeInsets.all(4.5),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.56),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  widget.isFavorite
                                      ? Icons.favorite_rounded
                                      : Icons.favorite_border_rounded,
                                  size: 13.5,
                                  color: widget.isFavorite
                                      ? AppColors.onAirRed
                                      : AppColors.ink,
                                ),
                              ),
                            ),
                          ),

                        if (hasRank)
                          const Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: 44,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Color(0xE6000000),
                                  ],
                                ),
                              ),
                            ),
                          ),

                        // Editorial rank and rating sit on a dedicated darkened poster footer.
                        if (hasRank || score != null || !widget.metadataFetched)
                          Positioned(
                            left: 8,
                            right: 8,
                            bottom: widget.watchProgress > 0 ? 8 : 6,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                if (hasRank)
                                  Text(
                                    '${widget.rankNumber}',
                                    style: TextStyle(
                                      fontFamily: AppFonts.display,
                                      fontSize: 23,
                                      fontWeight: FontWeight.w700,
                                      height: 0.88,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                      color: widget.rankNumber! <= 3
                                          ? AppColors.signalAmber
                                          : AppColors.ink,
                                      shadows: isAndroid
                                          ? null
                                          : const [
                                              Shadow(
                                                color: Colors.black87,
                                                blurRadius: 6,
                                              ),
                                            ],
                                    ),
                                  ),
                                const Spacer(),
                                if (score != null || !widget.metadataFetched)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.star_rounded,
                                        size: 11.5,
                                        color: score != null
                                            ? AppColors.signalAmber
                                            : AppColors.inkMuted,
                                      ),
                                      const SizedBox(width: 2.5),
                                      Text(
                                        score != null
                                            ? score.toStringAsFixed(1)
                                            : '…',
                                        style: TextStyle(
                                          fontSize: 11.2,
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                          color: score != null
                                              ? AppColors.ink
                                              : AppColors.inkMuted,
                                          shadows: isAndroid
                                              ? null
                                              : const [
                                                  Shadow(
                                                    color: Colors.black,
                                                    blurRadius: 5,
                                                  ),
                                                ],
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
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
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                AppColors.signalAmber,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.2,
                  fontWeight: highlighted ? FontWeight.w600 : FontWeight.w500,
                  color: highlighted
                      ? AppColors.ink
                      : AppColors.ink.withValues(alpha: 0.9),
                ),
              ),
              const SizedBox(height: 1.5),
              if (widget.year == null &&
                  (widget.subtitleExtra == null ||
                      widget.subtitleExtra!.isEmpty) &&
                  (widget.rankNumber != null ||
                      widget.topCenterPill == null ||
                      widget.topCenterPill!.isEmpty))
                const SizedBox(height: 12)
              else
                Row(
                  children: [
                    if (widget.year != null)
                      Text(
                        '${widget.year}',
                        style: const TextStyle(
                          fontSize: 10.6,
                          fontFeatures: [FontFeature.tabularFigures()],
                          color: AppColors.inkMuted,
                        ),
                      ),
                    if (widget.subtitleExtra != null &&
                        widget.subtitleExtra!.isNotEmpty) ...[
                      if (widget.year != null) const SizedBox(width: 6),
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceElevated,
                            borderRadius: BorderRadius.circular(AppRadii.small),
                            border: Border.all(color: AppColors.hairline),
                          ),
                          child: Text(
                            widget.subtitleExtra!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w500,
                              color: AppColors.inkSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (widget.rankNumber == null &&
                        widget.topCenterPill != null &&
                        widget.topCenterPill!.isNotEmpty) ...[
                      if (widget.year != null ||
                          (widget.subtitleExtra != null &&
                              widget.subtitleExtra!.isNotEmpty))
                        const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          widget.topCenterPill!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10.6,
                            color: AppColors.inkMuted,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
            ],
          );

          if (isAndroid) return cardContent;
          return AnimatedScale(
            scale: highlighted ? 1.018 : 1.0,
            duration: const Duration(milliseconds: 130),
            curve: Curves.easeOutCubic,
            child: cardContent,
          );
        },
      ),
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
