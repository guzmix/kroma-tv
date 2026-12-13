import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tv_focusable.dart';

/// Compact color-coded cinema rating pill (`★ 8.7`) used in OSD, search, and hero strips.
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
    final Color accent;
    if (score == null) {
      accent = AppColors.textMuted;
    } else if (score >= 8.0) {
      accent = AppColors.accentAmber;
    } else if (score >= 6.5) {
      accent = AppColors.accentCyan;
    } else {
      accent = AppColors.textSecondary;
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: large ? 10 : 7,
        vertical: large ? 5 : 3,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: large ? 0.68 : 0.76),
        borderRadius: BorderRadius.circular(large ? 8 : 6),
        border: Border.all(
          color: accent.withValues(alpha: score != null ? 0.65 : 0.28),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.star_rounded,
            size: large ? 17 : 12.5,
            color: accent,
          ),
          const SizedBox(width: 3),
          Text(
            score != null ? score.toStringAsFixed(1) : '···',
            style: TextStyle(
              fontSize: large ? 14 : 11,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: score != null ? Colors.white : AppColors.textMuted,
            ),
          ),
          if (large && score != null) ...[
            const Text(
              ' / 10',
              style: TextStyle(
                fontSize: 11.5,
                color: AppColors.textSecondary,
              ),
            ),
            if (source != null && source!.isNotEmpty) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  source!,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Multi-source rating breakdown showing the weighted average + IMDb + Letterboxd (with votes) + TMDB.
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
    final Color avgAccent = score == null
        ? AppColors.textMuted
        : score >= 8.0
            ? AppColors.accentAmber
            : score >= 6.5
                ? AppColors.accentCyan
                : AppColors.textSecondary;

    return Wrap(
      spacing: compact ? 6 : 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (score != null)
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 9 : 11,
              vertical: compact ? 4 : 5.5,
            ),
            decoration: BoxDecoration(
              color: avgAccent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: avgAccent.withValues(alpha: 0.65)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.star_rounded,
                  size: compact ? 14 : 17,
                  color: avgAccent,
                ),
                const SizedBox(width: 4),
                Text(
                  score.toStringAsFixed(1),
                  style: TextStyle(
                    fontSize: compact ? 13 : 15,
                    fontWeight: FontWeight.w900,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: Colors.white,
                  ),
                ),
                if (!compact) ...[
                  const SizedBox(width: 5),
                  Text(
                    'MEDIA',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: avgAccent,
                    ),
                  ),
                ],
              ],
            ),
          ),

        // IMDb chip
        if (imdbRating != null && imdbRating! > 0)
          _SourceScorePill(
            tag: 'IMDb',
            tagBg: const Color(0xFFF5C518),
            tagFg: const Color(0xFF0A0A0A),
            value: imdbRating!.toStringAsFixed(1),
            compact: compact,
          ),

        // Letterboxd chip (3 signature dots + 0..5★ + community vote count)
        if (letterboxdRating5 != null && letterboxdRating5! > 0)
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 7 : 9,
              vertical: compact ? 3.5 : 5,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFF14181C),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: const Color(0xFF00E054).withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _LetterboxdDots(),
                const SizedBox(width: 5),
                Text(
                  '${letterboxdRating5!.toStringAsFixed(1)}★',
                  style: TextStyle(
                    fontSize: compact ? 11.5 : 12.5,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: Colors.white,
                  ),
                ),
                if (voteCount > 0) ...[
                  const SizedBox(width: 4),
                  Text(
                    '(${formatVotes(voteCount)})',
                    style: TextStyle(
                      fontSize: compact ? 10 : 10.5,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF9AB0C4),
                    ),
                  ),
                ],
              ],
            ),
          ),

        // TMDB chip
        if (tmdbRating != null && tmdbRating! > 0 && !compact)
          _SourceScorePill(
            tag: 'TMDB',
            tagBg: const Color(0xFF01D277),
            tagFg: const Color(0xFF052418),
            value: tmdbRating!.toStringAsFixed(1),
            compact: compact,
          ),

        if (loading && imdbRating == null && letterboxdRating5 == null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(7),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 10,
                  height: 10,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: AppColors.accentCyan,
                  ),
                ),
                SizedBox(width: 6),
                Text(
                  'IMDb · Letterboxd...',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _SourceScorePill extends StatelessWidget {
  final String tag;
  final Color tagBg;
  final Color tagFg;
  final String value;
  final bool compact;

  const _SourceScorePill({
    required this.tag,
    required this.tagBg,
    required this.tagFg,
    required this.value,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 3 : 4.5,
      ),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
            decoration: BoxDecoration(
              color: tagBg,
              borderRadius: BorderRadius.circular(3.5),
            ),
            child: Text(
              tag,
              style: TextStyle(
                fontSize: compact ? 9 : 9.5,
                fontWeight: FontWeight.w900,
                color: tagFg,
                letterSpacing: 0.2,
              ),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            value,
            style: TextStyle(
              fontSize: compact ? 11.5 : 12.5,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: Colors.white,
            ),
          ),
        ],
      ),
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
          width: 7,
          height: 7,
          decoration: const BoxDecoration(
            color: Color(0xFFFF8000),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 2),
        Container(
          width: 7,
          height: 7,
          decoration: const BoxDecoration(
            color: Color(0xFF00E054),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 2),
        Container(
          width: 7,
          height: 7,
          decoration: const BoxDecoration(
            color: Color(0xFF40BCF4),
            shape: BoxShape.circle,
          ),
        ),
      ],
    );
  }
}

/// Nuvio-styled cinema vertical poster card:
/// Top-center rank/tag pill, bottom-center `★ 8.8` multi-source rating over deep fade,
/// subtle scale hover glow, and clean title + year below.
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
    _triggerLazyEnrichment();
  }

  @override
  void didUpdateWidget(covariant VodPosterCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.title != widget.title) {
      _requestedMeta = false;
      _triggerLazyEnrichment();
    }
  }

  void _triggerLazyEnrichment() {
    if (!_requestedMeta && !widget.metadataFetched && widget.onNeedMetadata != null) {
      _requestedMeta = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onNeedMetadata!();
      });
    }
  }

  Color _pillTint(int? rank) {
    if (rank == 1) return const Color(0xFFE5C158);
    if (rank == 2) return const Color(0xFFD0D8E2);
    if (rank == 3) return const Color(0xFFD9986A);
    return Colors.white;
  }

  @override
  Widget build(BuildContext context) {
    final pillText = widget.rankNumber != null
        ? '#${widget.rankNumber} Top'
        : widget.topCenterPill;
    final score = widget.rating;
    final starColor = score == null
        ? AppColors.textMuted
        : score >= 8.0
            ? const Color(0xFFFFC145)
            : score >= 6.5
                ? AppColors.accentCyan
                : const Color(0xFFA0AEC0);

    return TvFocusable(
      onTap: widget.onTap,
      builder: (context, highlighted, focused) => AnimatedScale(
        scale: highlighted ? 1.03 : 1.0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                decoration: BoxDecoration(
                  color: const Color(0xFF141820),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: focused
                        ? AppColors.accentCyan
                        : (highlighted
                            ? Colors.white.withValues(alpha: 0.78)
                            : Colors.white.withValues(alpha: 0.08)),
                    width: focused ? 2.2 : (highlighted ? 1.6 : 1),
                  ),
                  boxShadow: highlighted
                      ? [
                          BoxShadow(
                            color: focused
                                ? AppColors.accentCyan.withValues(alpha: 0.35)
                                : Colors.black.withValues(alpha: 0.7),
                            blurRadius: 22,
                            offset: const Offset(0, 10),
                          ),
                        ]
                      : [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.35),
                            blurRadius: 8,
                            offset: const Offset(0, 4),
                          ),
                        ],
                ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (widget.posterUrl != null &&
                            widget.posterUrl!.startsWith('http'))
                          CachedNetworkImage(
                            imageUrl: widget.posterUrl!,
                            fit: BoxFit.cover,
                            memCacheWidth: 340,
                            placeholder: (_, _) =>
                                _PosterFallback(title: widget.title),
                            errorWidget: (_, _, _) =>
                                _PosterFallback(title: widget.title),
                          )
                        else
                          _PosterFallback(title: widget.title),

                        // Bottom readability vignette (Nuvio style)
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: const [0.0, 0.52, 0.80, 1.0],
                                colors: [
                                  Colors.black.withValues(alpha: 0.18),
                                  Colors.transparent,
                                  Colors.black.withValues(alpha: 0.58),
                                  Colors.black.withValues(alpha: 0.92),
                                ],
                              ),
                            ),
                          ),
                        ),

                        // Top-center Nuvio ribbon pill (`#1 Top`, `4K`, `SERIE`)
                        if (pillText != null && pillText.isNotEmpty)
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 3.5,
                                ),
                                decoration: BoxDecoration(
                                  color: widget.rankNumber != null &&
                                          widget.rankNumber! <= 3
                                      ? _pillTint(widget.rankNumber)
                                          .withValues(alpha: 0.90)
                                      : Colors.black.withValues(alpha: 0.72),
                                  borderRadius: const BorderRadius.vertical(
                                    bottom: Radius.circular(8),
                                  ),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.14),
                                    width: 0.6,
                                  ),
                                ),
                                child: Text(
                                  pillText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.15,
                                    color: widget.rankNumber != null &&
                                            widget.rankNumber! <= 3
                                        ? const Color(0xFF0B0E14)
                                        : Colors.white.withValues(alpha: 0.94),
                                  ),
                                ),
                              ),
                            ),
                          ),

                        // Favorite heart (top-right on hover/focus or active)
                        if (highlighted || widget.isFavorite)
                          Positioned(
                            right: 7,
                            top: 7,
                            child: GestureDetector(
                              onTap: widget.onToggleFavorite,
                              child: Container(
                                padding: const EdgeInsets.all(5.5),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.68),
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
                                      ? AppColors.accentLive
                                      : Colors.white,
                                ),
                              ),
                            ),
                          ),

                        // Hover/focus subtle glass play badge
                        if (highlighted)
                          Center(
                            child: Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.92),
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.55),
                                    blurRadius: 16,
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.play_arrow_rounded,
                                color: Color(0xFF0A0D12),
                                size: 28,
                              ),
                            ),
                          ),

                        // Bottom-center crisp Nuvio rating (`★ 8.8`)
                        if (score != null || !widget.metadataFetched)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: widget.watchProgress > 0 ? 9 : 8,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.star_rounded,
                                  size: 13.5,
                                  color: starColor,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  score != null ? score.toStringAsFixed(1) : '···',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                    color: score != null
                                        ? Colors.white
                                        : AppColors.textMuted,
                                    shadows: const [
                                      Shadow(
                                        color: Colors.black,
                                        blurRadius: 6,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),

                        // Resume progress bar at very bottom
                        if (widget.watchProgress > 0)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: LinearProgressIndicator(
                              value: widget.watchProgress,
                              minHeight: 3.5,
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
              const SizedBox(height: 8),
              Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: highlighted ? FontWeight.w700 : FontWeight.w600,
                  color: highlighted ? Colors.white : const Color(0xFFE6ECF4),
                ),
              ),
              const SizedBox(height: 1.5),
              Text(
                _buildSubline(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.2,
                  color: Color(0xFF8190A3),
                ),
              ),
            ],
          ),
      ),
    );
  }

  String _buildSubline() {
    final parts = <String>[];
    if (widget.year != null) parts.add('${widget.year}');
    if (widget.subtitleExtra != null && widget.subtitleExtra!.isNotEmpty) {
      parts.add(widget.subtitleExtra!);
    }
    return parts.isEmpty ? ' ' : parts.join(' · ');
  }
}

class _PosterFallback extends StatelessWidget {
  final String title;
  const _PosterFallback({required this.title});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1A2232), Color(0xFF0C1018)],
        ),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.movie_creation_outlined,
            size: 30,
            color: Colors.white.withValues(alpha: 0.25),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFF9AA8BA),
            ),
          ),
        ],
      ),
    );
  }
}
