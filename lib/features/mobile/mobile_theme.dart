import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Mobile-specific OLED Cinema Quiet tokens aligned with KromaTV's palette.
class MobileColors {
  static const Color canvas = Color(0xFF060709);
  static const Color surface = Color(0xFF121419);
  static const Color surfaceRaised = Color(0xFF1B1E26);
  static const Color logoWell = Color(0xFF15181F);
  static const Color hairline = Color(0x16FFFFFF);
  static const Color hairlineStrong = Color(0x28FFFFFF);
  static const Color ink = AppColors.ink;
  static const Color inkSecondary = Color(0xFF8E94A3);
  static const Color inkMuted = Color(0xFF7C8292);
  static const Color accent = AppColors.signalAmber;
  static const Color liveRed = AppColors.onAirRed;
  static const Color playingGreen = AppColors.playingGreen;
}

/// Editorial KROMA wordmark for the mobile top bar.
class KromaWordmark extends StatelessWidget {
  const KromaWordmark({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const Text(
          'KROMA',
          style: TextStyle(
            fontFamily: AppFonts.display,
            fontSize: 27,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.8,
            color: MobileColors.ink,
            height: 1.0,
          ),
        ),
        const SizedBox(width: 5),
        Container(
          width: 6,
          height: 6,
          margin: const EdgeInsets.only(top: 2),
          decoration: const BoxDecoration(
            color: MobileColors.accent,
            shape: BoxShape.circle,
          ),
        ),
      ],
    );
  }
}

/// Large outlined BarlowCondensed rank numeral (1..25) that straddles the
/// left edge of Home carousel cards.
class OutlinedRankNumber extends StatelessWidget {
  final int rank;
  final double fontSize;

  static final Paint _strokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.6
    ..color = MobileColors.ink.withValues(alpha: 0.88);

  const OutlinedRankNumber({
    super.key,
    required this.rank,
    this.fontSize = 52,
  });

  @override
  Widget build(BuildContext context) {
    final text = '$rank';
    return Stack(
      children: [
        Text(
          text,
          style: TextStyle(
            fontFamily: AppFonts.display,
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
            height: 0.92,
            letterSpacing: -1.5,
            foreground: _strokePaint,
          ),
        ),
        Text(
          text,
          style: TextStyle(
            fontFamily: AppFonts.display,
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
            height: 0.92,
            letterSpacing: -1.5,
            color: MobileColors.canvas,
          ),
        ),
      ],
    );
  }
}

/// Clean rounded dark container for IPTV channel logos with crisp fallback.
class ChannelLogoTile extends StatelessWidget {
  static final RegExp _bracketedRegex = RegExp(r'\([^)]*\)|\[[^\]]*\]');
  static final RegExp _whitespaceRegex = RegExp(r'\s+');

  final String? logoUrl;
  final String channelName;
  final double width;
  final double height;
  final double borderRadius;
  final bool highlighted;

  const ChannelLogoTile({
    super.key,
    required this.logoUrl,
    required this.channelName,
    this.width = 64,
    this.height = 44,
    this.borderRadius = 9,
    this.highlighted = false,
  });

  String get _initials {
    final clean = channelName.replaceAll(_bracketedRegex, '').trim();
    final parts =
        clean.split(_whitespaceRegex).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'TV';
    if (parts.length == 1) {
      return parts.first
          .substring(0, parts.first.length.clamp(1, 3))
          .toUpperCase();
    }
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final url = logoUrl?.trim();
    final cacheW = (width * 2).round().clamp(64, 240);
    final cacheH = (height * 2).round().clamp(48, 180);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: MobileColors.logoWell,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: highlighted
              ? MobileColors.accent.withValues(alpha: 0.7)
              : MobileColors.hairline,
          width: highlighted ? 1.2 : 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      padding: const EdgeInsets.all(6),
      child: (url != null && url.isNotEmpty)
          ? CachedNetworkImage(
              imageUrl: url,
              fit: BoxFit.contain,
              memCacheWidth: cacheW,
              memCacheHeight: cacheH,
              maxWidthDiskCache: cacheW,
              maxHeightDiskCache: cacheH,
              filterQuality: FilterQuality.low,
              fadeInDuration: Duration.zero,
              fadeOutDuration: Duration.zero,
              errorWidget: (_, _, _) => _FallbackLogoLabel(initials: _initials),
              placeholder: (_, _) => _FallbackLogoLabel(initials: _initials),
            )
          : _FallbackLogoLabel(initials: _initials),
    );
  }
}

class _FallbackLogoLabel extends StatelessWidget {
  final String initials;
  const _FallbackLogoLabel({required this.initials});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(
        initials,
        maxLines: 1,
        overflow: TextOverflow.clip,
        style: const TextStyle(
          fontFamily: AppFonts.display,
          fontSize: 15,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: MobileColors.inkSecondary,
        ),
      ),
    );
  }
}

/// Poster / Backdrop image with graceful fallback and memory-friendly sizing.
class MobileMediaImage extends StatelessWidget {
  final String? imageUrl;
  final String fallbackTitle;
  final double? width;
  final double? height;
  final BoxFit fit;
  final double borderRadius;
  final int? cacheWidth;

  const MobileMediaImage({
    super.key,
    required this.imageUrl,
    required this.fallbackTitle,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius = 10,
    this.cacheWidth,
  });

  @override
  Widget build(BuildContext context) {
    final url = imageUrl?.trim();
    final memW = cacheWidth ??
        (width != null ? (width! * 2).round().clamp(120, 720) : 320);
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Container(
        width: width,
        height: height,
        color: MobileColors.surfaceRaised,
        child: (url != null && url.isNotEmpty)
            ? CachedNetworkImage(
                imageUrl: url,
                fit: fit,
                memCacheWidth: memW,
                maxWidthDiskCache: memW,
                filterQuality: FilterQuality.low,
                fadeInDuration: Duration.zero,
                fadeOutDuration: Duration.zero,
                errorWidget: (_, _, _) => _PlaceholderArt(title: fallbackTitle),
                placeholder: (_, _) => const SizedBox.shrink(),
              )
            : _PlaceholderArt(title: fallbackTitle),
      ),
    );
  }
}

class _PlaceholderArt extends StatelessWidget {
  final String title;
  const _PlaceholderArt({required this.title});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [MobileColors.surfaceRaised, MobileColors.surface],
        ),
      ),
      padding: const EdgeInsets.all(10),
      alignment: Alignment.bottomLeft,
      child: Text(
        title,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontFamily: AppFonts.sans,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: MobileColors.inkSecondary,
        ),
      ),
    );
  }
}

/// Actionable empty state following clear, conversational copy.
class MobileEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const MobileEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 38, color: MobileColors.inkMuted),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: MobileColors.ink,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 13,
                color: MobileColors.inkSecondary,
                height: 1.4,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              FilledButton(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
