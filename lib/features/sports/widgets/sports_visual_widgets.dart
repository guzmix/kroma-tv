import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/sport_event.dart';
import '../../../data/services/sports_events_service.dart';
import '../../../data/services/sports_team_branding.dart';
import '../../mobile/mobile_theme.dart';

final RegExp _emptyBracketsRe = RegExp(r'[\(\[\{][\s\|\-:/]*[\)\]\}]');
final RegExp _leadingSepRe = RegExp(r'^[\|\-:\s]+');
final RegExp _trailingSepRe = RegExp(r'[\|\-:\s]+$');
final RegExp _multiSpaceRe = RegExp(r'\s{2,}');
final RegExp _geoTagRe =
    RegExp(r'\s*\[(Geo-blocked|Not 24/7)\]', caseSensitive: false);
final RegExp _qualityTagRe = RegExp(
  r'(?<![A-Za-zÀ-ÿ0-9])(4k|uhd|fhd|full\s*hd|hd|sd|hevc|h\.?265|h\.?264|1080p|1080i|720p|576p|576i|480p|50fps|60fps|25fps|raw|vip|backup)(?![A-Za-zÀ-ÿ0-9])',
  caseSensitive: false,
);
final RegExp _groupSepRe = RegExp(r'\s*[·|•>/]\s*');
final RegExp _numPrefixRe = RegExp(r'^\d{1,3}\s*[\.\-–—:·\|]*\s*');
final RegExp _nonLettersRe = RegExp(r'[^A-Za-zÁÉÍÓÚÜÑÀÈÌÒÙÇáéíóúüñàèìòùç]');
final RegExp _lowerLetterRe = RegExp(r'[a-záéíóúüñàèìòùç]');
final RegExp _whitespaceRe = RegExp(r'\s+');

/// Resolves a club hex string (e.g. `"A50044"`) into a muted broadcast tint,
/// falling back to a deterministic tonal hue derived from the team name.
Color resolveClubAccentColor(String? colorHex, String seedName) {
  final parsed = _parseHexRgb(colorHex);
  if (parsed != null) {
    final hsl = HSLColor.fromColor(parsed);
    return hsl
        .withSaturation(hsl.saturation.clamp(0.28, 0.72))
        .withLightness(hsl.lightness.clamp(0.42, 0.62))
        .toColor();
  }
  final hash = seedName.codeUnits.fold<int>(
    17,
    (acc, c) => (acc * 31 + c) & 0xFFFF,
  );
  final hue = (hash % 360).toDouble();
  return HSLColor.fromAHSL(1.0, hue, 0.34, 0.48).toColor();
}

/// Resolves vivid, DAZN-style broadcast left/right panel colors for a diagonal
/// split sports card. Uses saturated club colors when available and stepped
/// slate surfaces when missing, offsetting nearly identical club hues so the
/// split always stays bold and clean.
({Color left, Color right}) resolveDiagonalTeamColors({
  required String? homeColorHex,
  required String? awayColorHex,
  required bool isMobile,
}) {
  final neutralLeft =
      isMobile ? MobileColors.surfaceRaised : AppColors.surfaceElevated;
  final neutralRight =
      isMobile ? MobileColors.logoWell : AppColors.surfaceLift;

  final leftParsed = _parseHexRgb(homeColorHex);
  final rightParsed = _parseHexRgb(awayColorHex);

  final left =
      leftParsed != null ? _calibratePanelColor(leftParsed) : neutralLeft;
  var right =
      rightParsed != null ? _calibratePanelColor(rightParsed) : neutralRight;

  final hslL = HSLColor.fromColor(left);
  final hslR = HSLColor.fromColor(right);
  final rawHueDiff = (hslL.hue - hslR.hue).abs();
  final hueDiff = rawHueDiff > 180 ? 360 - rawHueDiff : rawHueDiff;
  final lightDiff = (hslL.lightness - hslR.lightness).abs();
  final bothNeutralish = hslL.saturation < 0.14 && hslR.saturation < 0.14;

  if ((bothNeutralish || hueDiff < 24) && lightDiff < 0.10) {
    final targetLightness = hslR.lightness > 0.34
        ? (hslR.lightness - 0.11).clamp(0.18, 0.44)
        : (hslR.lightness + 0.11).clamp(0.22, 0.48);
    right = hslR.withLightness(targetLightness).toColor();
  }

  return (left: left, right: right);
}

Color _calibratePanelColor(Color raw) {
  final hsl = HSLColor.fromColor(raw);
  // Preserve neutral white/silver/black club palettes as crisp broadcast slate.
  if (hsl.saturation < 0.14) {
    return hsl
        .withSaturation(hsl.saturation.clamp(0.0, 0.08))
        .withLightness(hsl.lightness.clamp(0.22, 0.34))
        .toColor();
  }
  // Keep vivid DAZN-style broadcast club colors punchy while guarding bright
  // yellows/limes from washing out crests and white badges.
  final isBrightYellowBand = hsl.hue >= 42 && hsl.hue <= 74;
  final isDeepBlueBand = hsl.hue >= 205 && hsl.hue <= 255;
  final minLightness = isDeepBlueBand ? 0.24 : 0.31;
  final maxLightness = isBrightYellowBand ? 0.44 : 0.46;

  return hsl
      .withSaturation(hsl.saturation.clamp(0.62, 0.92))
      .withLightness(hsl.lightness.clamp(minLightness, maxLightness))
      .toColor();
}

/// Resolves a competition's signature broadcast accent color.
Color resolveCompetitionAccentColor(String competition, SportKind sport) {
  final norm = SportsEventsService.normalizeSearchText(competition);
  final branding = SportsBrandingCatalog.lookupCompetition(norm);
  if (branding != null) {
    final parsed = _parseHexRgb(branding.accentHex);
    if (parsed != null) return parsed;
  }
  return switch (sport) {
    SportKind.football => AppColors.signalAmber,
    SportKind.basketball => AppColors.signalAmber,
    SportKind.americanFootball => AppColors.signalAmber,
    SportKind.tennis => AppColors.signalAmber,
    SportKind.padel => AppColors.signalAmber,
    SportKind.motorsport => AppColors.onAirRed,
    SportKind.other => AppColors.signalAmber,
  };
}

/// Returns the best available competition emblem URL for [event].
String? resolveCompetitionLogoUrl(SportEvent event) {
  final direct = event.competitionLogoUrl?.trim();
  if (direct != null && direct.isNotEmpty) return direct;
  final norm = SportsEventsService.normalizeSearchText(event.competition);
  return SportsBrandingCatalog.lookupCompetitionLogo(norm);
}

/// Concise display name for the top-left competition badge inside each card.
String formatShortCompetitionName(String competition) {
  final trimmed = competition.trim();
  final norm = SportsEventsService.normalizeSearchText(trimmed);
  return switch (norm) {
    'champions league' => 'Champions',
    'europa league' => 'Europa League',
    'conference league' => 'Conference',
    'liga endesa acb' => 'Liga Endesa',
    'laliga hypermotion' => 'LaLiga 2',
    'supercopa de espana' => 'Supercopa',
    _ => trimmed,
  };
}

/// Strips broken empty brackets (`()`, `[]`, `{}`) and stray punctuation from
/// IPTV channel display names (e.g. `"() M+ VAMOS"` -> `"M+ VAMOS"`).
String sanitizeSportChannelName(String raw) {
  return raw
      .replaceAll(_emptyBracketsRe, ' ')
      .replaceAll(_leadingSepRe, '')
      .replaceAll(_trailingSepRe, '')
      .replaceAll(_multiSpaceRe, ' ')
      .trim();
}

/// Strips resolution/quality tags and broken brackets from a channel title so
/// modal headers and rows stay clean (e.g. `"(FHD) DAZN 1"` -> `"DAZN 1"`,
/// `"() M+ VAMOS"` -> `"M+ VAMOS"`).
String formatCleanChannelTitle(String rawName) {
  final stripped = rawName
      .replaceAll(_geoTagRe, '')
      .replaceAll(_qualityTagRe, '');
  final clean = sanitizeSportChannelName(stripped);
  return clean.isNotEmpty ? clean : sanitizeSportChannelName(rawName);
}

const Set<String> _preservedAcronyms = {
  'M+',
  'DAZN',
  'TV',
  'ESPN',
  'NBA',
  'NFL',
  'NHL',
  'MLB',
  'UFC',
  'WWE',
  'F1',
  'ACB',
  'PPV',
  'VIP',
  'UHD',
  'FHD',
  'HD',
  'SD',
  '4K',
  'ES',
  'UK',
  'US',
  'USA',
  'EU',
  'UEFA',
  'FIFA',
  'ATP',
  'WTA',
  'FIP',
  'TDP',
  'RTVE',
  'GOL',
  'BBC',
  'ITV',
  'TNT',
  'CBS',
  'NBC',
  'ABC',
  'FOX',
  'SKY',
};

const Map<String, String> _specialBrandCasings = {
  'LALIGA': 'LaLiga',
  'MOVISTAR+': 'Movistar+',
  'MOVISTAR': 'Movistar',
  'EUROSPORT': 'Eurosport',
  'MOTOGP': 'MotoGP',
  'BEIN': 'beIN',
};

const Set<String> _lowercaseSpanishConnectors = {
  'y',
  'e',
  'o',
  'u',
  'de',
  'del',
  'la',
  'las',
  'lo',
  'los',
  'el',
  'en',
  'por',
  'para',
  'con',
  'sin',
  'a',
  'al',
};

/// Cleans numeric sorting prefixes and ALL-CAPS noise from M3U group names
/// when rendering channel picker rows:
/// - `"02 · DEPORTES · FAVORITOS"` -> `"Favoritos"`
/// - `"09 · M+ DEPORTES Y DAZN"` -> `"M+ Deportes y DAZN"`
String formatCleanM3uGroupName(String rawGroup) {
  final trimmed = rawGroup.trim();
  if (trimmed.isEmpty) return 'General';

  final rawSegments = trimmed
      .split(_groupSepRe)
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  final cleanedSegments = <String>[];
  for (final seg in rawSegments) {
    final noNumPrefix = seg.replaceFirst(_numPrefixRe, '').trim();
    if (noNumPrefix.isEmpty) continue;
    cleanedSegments.add(noNumPrefix);
  }

  if (cleanedSegments.isEmpty) return 'General';

  final lastNorm = SportsEventsService.normalizeSearchText(cleanedSegments.last);
  if (lastNorm == 'favoritos' ||
      lastNorm == 'favorites' ||
      lastNorm == 'fav' ||
      lastNorm == 'favs') {
    return 'Favoritos';
  }

  if (cleanedSegments.length > 1) {
    final firstNorm =
        SportsEventsService.normalizeSearchText(cleanedSegments.first);
    if (firstNorm == 'deportes' ||
        firstNorm == 'sports' ||
        firstNorm == 'sport') {
      cleanedSegments.removeAt(0);
    }
  }

  return cleanedSegments.map(_smartTitleCaseM3uSegment).join(' · ');
}

String _smartTitleCaseM3uSegment(String segment) {
  final lettersOnly = segment.replaceAll(_nonLettersRe, '');
  final hasLower = lettersOnly.contains(_lowerLetterRe);
  if (hasLower) return segment;

  final words = segment.split(_whitespaceRe).where((w) => w.isNotEmpty).toList();
  final formatted = <String>[];
  for (var i = 0; i < words.length; i++) {
    final word = words[i];
    final upper = word.toUpperCase();
    if (_specialBrandCasings.containsKey(upper)) {
      formatted.add(_specialBrandCasings[upper]!);
      continue;
    }
    if (_preservedAcronyms.contains(upper)) {
      formatted.add(upper);
      continue;
    }
    final lower = word.toLowerCase();
    if (i > 0 && _lowercaseSpanishConnectors.contains(lower)) {
      formatted.add(lower);
      continue;
    }
    if (lower.length == 1) {
      formatted.add(upper);
      continue;
    }
    formatted.add('${lower[0].toUpperCase()}${lower.substring(1)}');
  }
  return formatted.join(' ');
}

/// Returns true if a signal belongs to Favorites (either marked favorite or
/// originating from a Favorites M3U group).
bool isFavoriteChannelGroup(String groupName, {bool isFavoriteFlag = false}) {
  if (isFavoriteFlag) return true;
  final norm = SportsEventsService.normalizeSearchText(groupName);
  return norm.contains('favorit') || norm == 'fav' || norm == 'favs';
}

/// Clean card/hero/modal event headline without duplicating the live/final
/// score already displayed on the artwork pill (e.g. `"Real Madrid vs FC Barcelona"`
/// or `"Spanish GP"`).
String formatSportCardHeadline(
  SportEvent event, {
  String? parsedPassHeadline,
}) {
  if (event.hasMatchup) {
    return '${event.homeTeam} vs ${event.awayTeam}';
  }
  return parsedPassHeadline ?? parseEventPassTitle(event.title).headline;
}

/// Clean event headline for modal headers (e.g. `"Bears vs Packers"` or
/// `"Spanish GP"`).
String formatModalEventTitle(SportEvent event) =>
    formatSportCardHeadline(event);

Color? _parseHexRgb(String? raw) {
  if (raw == null) return null;
  final clean = raw.trim().replaceAll('#', '');
  if (clean.length != 6) return null;
  final rgb = int.tryParse(clean, radix: 16);
  if (rgb == null) return null;
  final r = (rgb >> 16) & 0xFF;
  final g = (rgb >> 8) & 0xFF;
  final b = rgb & 0xFF;
  return Color.fromARGB(255, r, g, b);
}

IconData sportKindIcon(SportKind kind) {
  return switch (kind) {
    SportKind.football => Icons.sports_soccer_rounded,
    SportKind.basketball => Icons.sports_basketball_rounded,
    SportKind.americanFootball => Icons.sports_football_rounded,
    SportKind.tennis => Icons.sports_tennis_rounded,
    SportKind.padel => Icons.sports_tennis_outlined,
    SportKind.motorsport => Icons.sports_motorsports_rounded,
    SportKind.other => Icons.emoji_events_outlined,
  };
}

/// Short, scannable club display label for compact sports cards
/// (e.g. `"Indianapolis Colts"` -> `"Colts"`, `"Real Madrid"` -> `"Real Madrid"`).
String formatCompactTeamLabel(String fullName, {String? abbr}) {
  final clean = fullName.trim();
  if (clean.length <= 13) return clean;
  final parts = clean.split(_whitespaceRe).where((p) => p.isNotEmpty).toList();
  if (parts.length >= 2) {
    final first = parts.first.toLowerCase();
    // Preserve European prefixes like "Real Madrid", "FC Barcelona", "AC Milan"
    if (first == 'real' ||
        first == 'fc' ||
        first == 'ac' ||
        first == 'cd' ||
        first == 'rc' ||
        first == 'sd' ||
        first == 'ud' ||
        first == 'atletico' ||
        first == 'atlético' ||
        first == 'athletic' ||
        first == 'inter' ||
        first == 'paris' ||
        first == 'manchester' ||
        first == 'bayern') {
      final two = '${parts[0]} ${parts[1]}';
      return two.length <= 16 ? two : parts[1];
    }
    // US franchises ("Indianapolis Colts", "Los Angeles Lakers", "New Orleans Pelicans")
    // -> iconic nickname ("Colts", "Lakers", "Pelicans").
    final last = parts.last;
    if (last.length >= 3) return last;
  }
  if (abbr != null && abbr.trim().isNotEmpty) return abbr.trim().toUpperCase();
  return clean;
}

/// Pure, iconic 16:9 diagonal split artwork for two-team matchups:
/// vivid DAZN-style diagonal club split, large flat team crests, centered
/// live/final score when active, competition emblem top-left, crisp white
/// kickoff time pill top-right, and optional broadcast channel badge bottom-left.
class DiagonalMatchupArtwork extends StatelessWidget {
  final SportEvent event;
  final bool isMobile;
  final bool showChannelBadge;

  const DiagonalMatchupArtwork({
    super.key,
    required this.event,
    this.isMobile = false,
    this.showChannelBadge = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = resolveDiagonalTeamColors(
      homeColorHex: event.homeColorHex,
      awayColorHex: event.awayColorHex,
      isMobile: isMobile,
    );
    final hasChannelOverlay = showChannelBadge && event.hasChannels;

    return AspectRatio(
      aspectRatio: 16 / 9,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final crestSize = (constraints.maxHeight * 0.44).clamp(40.0, 62.0);
          return Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: _DiagonalSplitPainter(
                  leftColor: colors.left,
                  rightColor: colors.right,
                ),
              ),
              const _ArtworkDarkeningScrim(),

              // Center stage: pure large team crests + centered score when live/finished
              Padding(
                padding: EdgeInsets.fromLTRB(
                  14,
                  24,
                  14,
                  hasChannelOverlay ? 24 : 10,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Center(
                        child: FlatTeamCrest(
                          teamName: event.homeTeam!,
                          logoUrl: event.homeLogoUrl,
                          abbr: event.homeAbbr,
                          size: crestSize,
                        ),
                      ),
                    ),
                    if (event.hasScore)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.canvas.withValues(alpha: 0.80),
                            borderRadius: BorderRadius.circular(AppRadii.sm),
                          ),
                          child: Text(
                            '${event.homeScore} - ${event.awayScore}',
                            style: const TextStyle(
                              fontFamily: AppFonts.display,
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              fontFeatures: [FontFeature.tabularFigures()],
                              color: AppColors.ink,
                              height: 1.0,
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: Center(
                        child: FlatTeamCrest(
                          teamName: event.awayTeam!,
                          logoUrl: event.awayLogoUrl,
                          abbr: event.awayAbbr,
                          size: crestSize,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              _CardTopOverlayBar(event: event),
              if (hasChannelOverlay) _CardChannelOverlayBadge(event: event),
            ],
          );
        },
      ),
    );
  }
}

/// Pure, clean 16:9 artwork for non-team sports events (Fórmula 1, MotoGP,
/// Tenis, Pádel, UFC): vivid competition gradient, centered emblem, top
/// status/time bar, and optional broadcast channel badge bottom-left.
class DiagonalCompetitionArtwork extends StatelessWidget {
  final SportEvent event;
  final bool isMobile;
  final bool showChannelBadge;

  const DiagonalCompetitionArtwork({
    super.key,
    required this.event,
    this.isMobile = false,
    this.showChannelBadge = false,
  });

  @override
  Widget build(BuildContext context) {
    final accent = resolveCompetitionAccentColor(event.competition, event.sport);
    final baseColor = _calibratePanelColor(accent);
    final hsl = HSLColor.fromColor(baseColor);
    final rightColor = hsl
        .withLightness((hsl.lightness - 0.13).clamp(0.14, 0.30))
        .toColor();
    final compLogoUrl = resolveCompetitionLogoUrl(event);
    final hasChannelOverlay = showChannelBadge && event.hasChannels;

    return AspectRatio(
      aspectRatio: 16 / 9,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final emblemSize = (constraints.maxHeight * 0.44).clamp(42.0, 64.0);
          return Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [baseColor, rightColor],
                  ),
                ),
              ),
              const _ArtworkDarkeningScrim(),
              Padding(
                padding: EdgeInsets.only(
                  top: 16,
                  bottom: hasChannelOverlay ? 14 : 0,
                ),
                child: Center(
                  child: CompetitionLogoBadge(
                    logoUrl: compLogoUrl,
                    sport: event.sport,
                    accentColor: AppColors.ink,
                    size: emblemSize,
                    withWell: false,
                    isMobile: isMobile,
                  ),
                ),
              ),
              _CardTopOverlayBar(event: event, logoUrlOverride: compLogoUrl),
              if (hasChannelOverlay) _CardChannelOverlayBadge(event: event),
            ],
          );
        },
      ),
    );
  }
}

/// Top overlay bar shared by matchup and non-team sports cards:
/// unboxed competition emblem + short name on the left; live clock, FINAL,
/// or DAZN-style crisp white kickoff time box on the right.
class _CardTopOverlayBar extends StatelessWidget {
  final SportEvent event;
  final String? logoUrlOverride;

  const _CardTopOverlayBar({
    required this.event,
    this.logoUrlOverride,
  });

  @override
  Widget build(BuildContext context) {
    final logoUrl = logoUrlOverride ?? resolveCompetitionLogoUrl(event);
    final label = formatShortCompetitionName(event.competition);
    final detail = event.statusDetail?.trim();
    final hasExtraClock = detail != null &&
        detail.isNotEmpty &&
        detail.toLowerCase() != 'en directo';
    final local = event.startTimeLocal;
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');

    return Positioned(
      left: 11,
      right: 11,
      top: 9,
      child: Row(
        children: [
          if (logoUrl != null && logoUrl.isNotEmpty) ...[
            CachedNetworkImage(
              imageUrl: logoUrl,
              width: 16,
              height: 16,
              fit: BoxFit.contain,
              memCacheWidth: 48,
              memCacheHeight: 48,
              maxWidthDiskCache: 64,
              maxHeightDiskCache: 64,
              fadeInDuration: Duration.zero,
              filterQuality: FilterQuality.low,
              placeholder: (_, _) => const SizedBox(width: 16, height: 16),
              errorWidget: (_, _, _) => const SizedBox.shrink(),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.white.withValues(alpha: 0.94),
                shadows: const [
                  Shadow(color: Colors.black87, blurRadius: 8),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (event.isLive)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.onAirRed,
                borderRadius: BorderRadius.circular(AppRadii.xs),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.30),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Text(
                hasExtraClock ? 'LIVE · $detail' : 'EN DIRECTO',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                  fontFeatures: [FontFeature.tabularFigures()],
                  color: AppColors.canvas,
                  height: 1.05,
                ),
              ),
            )
          else if (event.isFinished)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.canvas.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(AppRadii.xs),
              ),
              child: const Text(
                'FINAL',
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                  color: AppColors.ink,
                  height: 1.05,
                ),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(AppRadii.xs),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.28),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Text(
                '$hh:$mm',
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                  color: AppColors.canvas,
                  height: 1.05,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Compact broadcast channel badge placed in the bottom-left corner of the
/// artwork when a local IPTV channel matches the event (showing channel logo,
/// clean channel name, and extra channel count when multiple signals exist).
class _CardChannelOverlayBadge extends StatelessWidget {
  final SportEvent event;

  const _CardChannelOverlayBadge({required this.event});

  @override
  Widget build(BuildContext context) {
    final primary = event.matchedChannels.first;
    final cleanName = formatCleanChannelTitle(primary.displayName);
    if (cleanName.isEmpty) return const SizedBox.shrink();
    final logoUrl = primary.primaryChannel.logoUrl?.trim();
    final extraChannels = event.matchedChannels.length - 1;

    return Positioned(
      left: 10,
      bottom: 8,
      right: 10,
      child: Align(
        alignment: Alignment.bottomLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.canvas.withValues(alpha: 0.84),
            borderRadius: BorderRadius.circular(AppRadii.sm),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.16),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (logoUrl != null && logoUrl.isNotEmpty) ...[
                CachedNetworkImage(
                  imageUrl: logoUrl,
                  width: 14,
                  height: 14,
                  fit: BoxFit.contain,
                  memCacheWidth: 42,
                  memCacheHeight: 42,
                  fadeInDuration: Duration.zero,
                  filterQuality: FilterQuality.low,
                  placeholder: (_, _) => Icon(
                    Icons.live_tv_rounded,
                    size: 12,
                    color: event.isLive
                        ? AppColors.playingGreen
                        : AppColors.inkSecondary,
                  ),
                  errorWidget: (_, _, _) => Icon(
                    Icons.live_tv_rounded,
                    size: 12,
                    color: event.isLive
                        ? AppColors.playingGreen
                        : AppColors.inkSecondary,
                  ),
                ),
                const SizedBox(width: 5),
              ] else ...[
                Icon(
                  Icons.live_tv_rounded,
                  size: 12,
                  color: event.isLive
                      ? AppColors.playingGreen
                      : AppColors.signalAmber,
                ),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                  cleanName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                    height: 1.1,
                  ),
                ),
              ),
              if (extraChannels > 0) ...[
                const SizedBox(width: 5),
                Text(
                  '+$extraChannels',
                  style: const TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: AppColors.signalAmber,
                    height: 1.1,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Subtle edge-only scrim protecting top competition text and bottom channel
/// badges while keeping the center vivid team colors bright and crisp.
class _ArtworkDarkeningScrim extends StatelessWidget {
  const _ArtworkDarkeningScrim();

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0.0, 0.30, 0.72, 1.0],
              colors: [
                Colors.black.withValues(alpha: 0.30),
                Colors.transparent,
                Colors.transparent,
                Colors.black.withValues(alpha: 0.24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DiagonalSplitPainter extends CustomPainter {
  final Color leftColor;
  final Color rightColor;

  const _DiagonalSplitPainter({
    required this.leftColor,
    required this.rightColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final topSplit = w * 0.555;
    final bottomSplit = w * 0.445;

    final leftPath = Path()
      ..moveTo(0, 0)
      ..lineTo(topSplit, 0)
      ..lineTo(bottomSplit, h)
      ..lineTo(0, h)
      ..close();

    final paint = Paint()..isAntiAlias = true;
    // Fill full canvas with rightColor first so anti-aliasing along the seam
    // never reveals a 1px background gap.
    paint.color = rightColor;
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
    paint.color = leftColor;
    canvas.drawPath(leftPath, paint);
  }

  @override
  bool shouldRepaint(covariant _DiagonalSplitPainter oldDelegate) =>
      oldDelegate.leftColor != leftColor ||
      oldDelegate.rightColor != rightColor;
}

/// Clean, flat team crest with zero radial halo, circular frame, or drop glow.
/// Falls back to a crisp `BarlowCondensed` monogram when no logo URL exists.
class FlatTeamCrest extends StatelessWidget {
  final String teamName;
  final String? logoUrl;
  final String? abbr;
  final double size;

  const FlatTeamCrest({
    super.key,
    required this.teamName,
    required this.logoUrl,
    required this.abbr,
    this.size = 52,
  });

  @override
  Widget build(BuildContext context) {
    final url = logoUrl?.trim();
    final monogram = (abbr != null && abbr!.trim().isNotEmpty)
        ? abbr!.trim().toUpperCase()
        : SportsBrandingCatalog.buildMonogram(teamName);

    final fallback = Center(
      child: Text(
        monogram,
        maxLines: 1,
        overflow: TextOverflow.clip,
        style: TextStyle(
          fontFamily: AppFonts.display,
          fontSize: (size * 0.44).round().clamp(16, 26).toDouble(),
          fontWeight: FontWeight.w700,
          letterSpacing: 1.0,
          color: AppColors.ink,
          height: 1.0,
        ),
      ),
    );

    final cacheDim = (size * 2.5).round();
    return SizedBox(
      width: size,
      height: size,
      child: (url != null && url.isNotEmpty)
          ? CachedNetworkImage(
              imageUrl: url,
              fit: BoxFit.contain,
              memCacheWidth: cacheDim,
              memCacheHeight: cacheDim,
              maxWidthDiskCache: 160,
              maxHeightDiskCache: 160,
              fadeInDuration: Duration.zero,
              filterQuality: FilterQuality.low,
              placeholder: (_, _) => fallback,
              errorWidget: (_, _, _) => fallback,
            )
          : fallback,
    );
  }
}

/// Official competition/league emblem. Used flat inside diagonal artwork
/// (`withWell: false`) or framed inside channel picker headers (`withWell: true`).
class CompetitionLogoBadge extends StatelessWidget {
  final String? logoUrl;
  final SportKind sport;
  final Color? accentColor;
  final double size;
  final bool withWell;
  final bool isMobile;

  const CompetitionLogoBadge({
    super.key,
    required this.logoUrl,
    required this.sport,
    this.accentColor,
    this.size = 28,
    this.withWell = true,
    this.isMobile = false,
  });

  @override
  Widget build(BuildContext context) {
    final url = logoUrl?.trim();
    final tint = accentColor ?? AppColors.signalAmber;
    final Widget iconFallback = Icon(
      sportKindIcon(sport),
      size: withWell ? size * 0.54 : size * 0.72,
      color: tint,
    );

    final image = (url != null && url.isNotEmpty)
        ? CachedNetworkImage(
            imageUrl: url,
            width: withWell ? size * 0.72 : size,
            height: withWell ? size * 0.72 : size,
            fit: BoxFit.contain,
            memCacheWidth: (size * 3).round(),
            fadeInDuration: AppMotion.duration(
              context,
              const Duration(milliseconds: 120),
            ),
            placeholder: (_, _) => iconFallback,
            errorWidget: (_, _, _) => iconFallback,
          )
        : iconFallback;

    if (!withWell) {
      return SizedBox(
        width: size,
        height: size,
        child: Center(child: image),
      );
    }

    final wellBg = isMobile ? MobileColors.logoWell : AppColors.canvas;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: wellBg.withValues(alpha: 0.85),
        borderRadius:
            BorderRadius.circular(size >= 40 ? AppRadii.lg : AppRadii.md),
        border: Border.all(
          color: tint.withValues(alpha: 0.36),
          width: 1,
        ),
      ),
      alignment: Alignment.center,
      child: image,
    );
  }
}

/// Splits a non-matchup event title (e.g. `"Spanish GP · Race"` or
/// `"Gran Premio de Italia - Clasificación"`) into headline + optional session
/// tag for the card metadata line.
({String headline, String? sessionTag}) parseEventPassTitle(String rawTitle) {
  final trimmed = rawTitle.trim();
  final dotIdx = trimmed.indexOf('·');
  if (dotIdx > 0 && dotIdx < trimmed.length - 1) {
    final left = trimmed.substring(0, dotIdx).trim();
    final right = trimmed.substring(dotIdx + 1).trim();
    if (left.isNotEmpty && right.isNotEmpty) {
      return (headline: left, sessionTag: _translateMotorsportSession(right));
    }
  }
  final colonIdx = trimmed.indexOf(':');
  if (colonIdx > 0 && colonIdx < trimmed.length - 2) {
    final left = trimmed.substring(0, colonIdx).trim();
    final right = trimmed.substring(colonIdx + 1).trim();
    if (left.length <= 24 && right.length >= 4) {
      return (headline: right, sessionTag: left);
    }
  }
  return (headline: trimmed, sessionTag: null);
}

String _translateMotorsportSession(String raw) {
  final lower = raw.toLowerCase();
  if (lower == 'race') return 'Carrera';
  if (lower == 'qualifying' || lower == 'quali') return 'Clasificación';
  if (lower.contains('sprint shootout') || lower.contains('sprint quali')) {
    return 'Clasif. Sprint';
  }
  if (lower == 'sprint') return 'Sprint';
  if (lower.contains('practice 1')) return 'Libres 1';
  if (lower.contains('practice 2')) return 'Libres 2';
  if (lower.contains('practice 3')) return 'Libres 3';
  return raw;
}

/// Compact dark tile rendering the real IPTV channel logo (`ch.logoUrl`) with a
/// sharp `BarlowCondensed` monogram fallback (used inside channel pickers).
class SportChannelLogoWell extends StatelessWidget {
  final String? logoUrl;
  final String channelName;
  final double width;
  final double height;
  final bool highlighted;
  final bool isMobile;

  const SportChannelLogoWell({
    super.key,
    required this.logoUrl,
    required this.channelName,
    this.width = 40,
    this.height = 26,
    this.highlighted = false,
    this.isMobile = false,
  });

  @override
  Widget build(BuildContext context) {
    final wellBg = isMobile ? MobileColors.logoWell : AppColors.canvas;
    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;
    final url = logoUrl?.trim();
    final initials = SportsBrandingCatalog.buildMonogram(channelName);

    final fallback = Center(
      child: Text(
        initials,
        maxLines: 1,
        overflow: TextOverflow.clip,
        style: TextStyle(
          fontFamily: AppFonts.display,
          fontSize: height >= 30 ? 13 : 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: AppColors.inkSecondary,
          height: 1.0,
        ),
      ),
    );

    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      decoration: BoxDecoration(
        color: wellBg,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(
          color: highlighted
              ? AppColors.playingGreen.withValues(alpha: 0.45)
              : hairline,
          width: 0.9,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: (url != null && url.isNotEmpty)
          ? CachedNetworkImage(
              imageUrl: url,
              fit: BoxFit.contain,
              memCacheWidth: (width * 2.5).round(),
              fadeInDuration: AppMotion.duration(
                context,
                const Duration(milliseconds: 120),
              ),
              placeholder: (_, _) => fallback,
              errorWidget: (_, _, _) => fallback,
            )
          : fallback,
    );
  }
}

/// Clean single-line bottom metadata prioritizing kickoff time and sanitized
/// channel name (or an explicit `Sin canal en tu EPG` notice when no direct
/// EPG broadcast exists):
/// e.g. `17:00 • M+ Baloncesto 3`, `14:00 • Carrera • DAZN F1`, or
/// `21:00 • Sin canal en tu EPG`.
String formatCardMetaLine(
  SportEvent event, {
  String? sessionTag,
}) {
  final parts = <String>[formatClockHm(event.startTimeLocal)];

  if (sessionTag != null && sessionTag.trim().isNotEmpty) {
    parts.add(sessionTag.trim());
  }

  if (event.hasChannels) {
    final channelLabel =
        sanitizeSportChannelName(event.matchedChannels.first.displayName);
    if (channelLabel.isNotEmpty) {
      parts.add(channelLabel);
    }
  } else {
    parts.add('Sin canal en tu EPG');
  }

  return parts.join(' • ');
}

/// Concise official broadcast line displayed when an event has no direct match
/// in the user's local EPG (e.g. `Dónde verlo: Netflix`).
String? formatOfficialBroadcastLine(SportEvent event) {
  if (!event.hasOfficialBroadcasts) return null;
  return 'Dónde verlo: ${event.officialBroadcastSummary}';
}

/// Concise single-line label for the compact Date filter rail:
/// `Hoy`, `Mañana`, `Vie 25`, `Sáb 26`, ...
String formatCompactDayChipLabel(DateTime day, DateTime nowLocal) {
  const shortDays = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
  final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
  final diff = day.difference(today).inDays;
  if (diff == 0) return 'Hoy';
  if (diff == 1) return 'Mañana';
  if (diff == -1) return 'Ayer';
  return '${shortDays[(day.weekday - 1).clamp(0, 6)]} ${day.day}';
}

/// Formats a local [DateTime] into a concise Spanish relative countdown (e.g.
/// `En 45 min`, `En 2h 15m`, `Mañana`).
String formatRelativeCountdown(DateTime startLocal, DateTime nowLocal) {
  final diff = startLocal.difference(nowLocal);
  if (diff.inMinutes <= 0) return 'Comienza ya';
  if (diff.inMinutes < 60) return 'En ${diff.inMinutes} min';
  if (diff.inHours < 12) {
    final mins = diff.inMinutes % 60;
    return mins == 0 ? 'En ${diff.inHours}h' : 'En ${diff.inHours}h ${mins}m';
  }
  final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
  final target = DateTime(startLocal.year, startLocal.month, startLocal.day);
  final days = target.difference(today).inDays;
  if (days == 0) return 'Hoy';
  if (days == 1) return 'Mañana';
  const weekdaysShort = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
  return '${weekdaysShort[(startLocal.weekday - 1).clamp(0, 6)]} ${startLocal.day}';
}

String formatClockHm(DateTime local) {
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

/// Editorial Spanish day title for day-grouped sections (e.g.
/// `Hoy, miércoles 23 de diciembre`, `Mañana, jueves 24 de diciembre`).
String formatEditorialDayTitle(DateTime day, DateTime nowLocal) {
  const weekdays = [
    'lunes',
    'martes',
    'miércoles',
    'jueves',
    'viernes',
    'sábado',
    'domingo',
  ];
  const months = [
    'enero',
    'febrero',
    'marzo',
    'abril',
    'mayo',
    'junio',
    'julio',
    'agosto',
    'septiembre',
    'octubre',
    'noviembre',
    'diciembre',
  ];
  final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
  final diff = day.difference(today).inDays;
  final wd = weekdays[(day.weekday - 1).clamp(0, 6)];
  final mo = months[(day.month - 1).clamp(0, 11)];

  if (diff == 0) return 'Hoy, $wd ${day.day} de $mo';
  if (diff == 1) return 'Mañana, $wd ${day.day} de $mo';
  if (diff == -1) return 'Ayer, $wd ${day.day} de $mo';
  final capWd = '${wd[0].toUpperCase()}${wd.substring(1)}';
  return '$capWd ${day.day} de $mo';
}

/// Structured editorial date labels for the DAZN-style left date column:
/// e.g. `HOY / 27 / DIC`, `MAÑANA / 28 / DIC`, `MAR / 29 / DIC`.
({
  String eyebrow,
  String dayNumber,
  String monthShort,
  bool isToday,
  bool isTomorrow,
}) formatSideRailDateParts(DateTime day, DateTime nowLocal) {
  const shortWeekdays = ['LUN', 'MAR', 'MIÉ', 'JUE', 'VIE', 'SÁB', 'DOM'];
  const shortMonths = [
    'ENE',
    'FEB',
    'MAR',
    'ABR',
    'MAY',
    'JUN',
    'JUL',
    'AGO',
    'SEP',
    'OCT',
    'NOV',
    'DIC',
  ];
  final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
  final diff = day.difference(today).inDays;
  final eyebrow = switch (diff) {
    0 => 'HOY',
    1 => 'MAÑANA',
    -1 => 'AYER',
    _ => shortWeekdays[(day.weekday - 1).clamp(0, 6)],
  };
  return (
    eyebrow: eyebrow,
    dayNumber: day.day.toString().padLeft(2, '0'),
    monthShort: shortMonths[(day.month - 1).clamp(0, 11)],
    isToday: diff == 0,
    isTomorrow: diff == 1,
  );
}
