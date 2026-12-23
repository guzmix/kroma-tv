import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/sport_event.dart';
import '../../../data/services/sports_events_service.dart';
import '../../../data/services/sports_team_branding.dart';
import '../../mobile/mobile_theme.dart';

/// Resolves a club hex string (e.g. `"A50044"`) into a muted broadcast tint,
/// falling back to a deterministic low-saturation tonal hue derived from the
/// team name so every club has an authentic, cinema-quiet visual signature
/// without using hardcoded opaque hex literals in UI widgets.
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

/// Resolves a competition's signature broadcast accent color (used at low alpha
/// for the top hairline rail, tournament crest frame, and Event Pass backdrop).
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
    SportKind.padel => AppColors.playingGreen,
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
    SportKind.padel => Icons.sports_tennis_rounded,
    SportKind.motorsport => Icons.sports_motorsports_rounded,
    SportKind.other => Icons.emoji_events_outlined,
  };
}

/// Large, broadcast-grade team crest medallion.
///
/// Renders the official transparent PNG crest over a subtle club-tinted halo.
/// When a team has no online logo, renders a bespoke heraldic shield with a
/// crisp `BarlowCondensed` 3-letter monogram instead of a generic icon.
class SportTeamCrest extends StatelessWidget {
  final String teamName;
  final String? logoUrl;
  final String? abbr;
  final String? colorHex;
  final SportKind sport;
  final double size;
  final bool isMobile;

  const SportTeamCrest({
    super.key,
    required this.teamName,
    required this.logoUrl,
    required this.abbr,
    required this.colorHex,
    required this.sport,
    this.size = 56,
    this.isMobile = false,
  });

  @override
  Widget build(BuildContext context) {
    final accent = resolveClubAccentColor(colorHex, teamName);
    final wellColor =
        isMobile ? MobileColors.logoWell : AppColors.surfaceElevated;
    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;
    final url = logoUrl?.trim();
    final monogram = (abbr != null && abbr!.trim().isNotEmpty)
        ? abbr!.trim().toUpperCase()
        : SportsBrandingCatalog.buildMonogram(teamName);

    final fallback = _HeraldicShieldBadge(
      monogram: monogram,
      accent: accent,
      size: size * 0.78,
    );

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            accent.withValues(alpha: 0.20),
            wellColor.withValues(alpha: 0.92),
          ],
          stops: const [0.0, 0.88],
        ),
        border: Border.all(
          color: accent.withValues(alpha: 0.28),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.14),
            blurRadius: size * 0.32,
            spreadRadius: 0,
          ),
        ],
      ),
      child: Container(
        margin: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: hairline, width: 0.6),
        ),
        padding: EdgeInsets.all(size * 0.13),
        alignment: Alignment.center,
        child: (url != null && url.isNotEmpty)
            ? CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.contain,
                memCacheWidth: (size * 2.5).round(),
                fadeInDuration: AppMotion.duration(
                  context,
                  const Duration(milliseconds: 140),
                ),
                placeholder: (_, _) => fallback,
                errorWidget: (_, _, _) => fallback,
              )
            : fallback,
      ),
    );
  }
}

class _HeraldicShieldBadge extends StatelessWidget {
  final String monogram;
  final Color accent;
  final double size;

  const _HeraldicShieldBadge({
    required this.monogram,
    required this.accent,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    final fontSize = (size * 0.34).round().clamp(12, 24).toDouble();
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ShieldPainter(accent: accent),
        child: Center(
          child: Padding(
            padding: EdgeInsets.only(bottom: size * 0.06),
            child: Text(
              monogram,
              maxLines: 1,
              overflow: TextOverflow.clip,
              style: TextStyle(
                fontFamily: AppFonts.display,
                fontSize: fontSize,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
                color: AppColors.ink,
                height: 1.0,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShieldPainter extends CustomPainter {
  final Color accent;
  const _ShieldPainter({required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final path = Path()
      ..moveTo(w * 0.5, h * 0.06)
      ..lineTo(w * 0.88, h * 0.20)
      ..lineTo(w * 0.84, h * 0.58)
      ..quadraticBezierTo(w * 0.78, h * 0.82, w * 0.5, h * 0.94)
      ..quadraticBezierTo(w * 0.22, h * 0.82, w * 0.16, h * 0.58)
      ..lineTo(w * 0.12, h * 0.20)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          accent.withValues(alpha: 0.36),
          AppColors.surface.withValues(alpha: 0.94),
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = accent.withValues(alpha: 0.72);

    canvas.drawPath(path, fillPaint);
    canvas.drawPath(path, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _ShieldPainter oldDelegate) =>
      oldDelegate.accent != accent;
}

/// Official competition/league emblem rendered cleanly in a framed dark
/// medallion tinted subtly by the tournament's signature hue.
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
    final Widget iconFallback = sport == SportKind.padel
        ? CustomPaint(
            size: Size.square(withWell ? size * 0.62 : size * 0.84),
            painter: _PadelEmblemPainter(accent: tint),
          )
        : Icon(
            sportKindIcon(sport),
            size: withWell ? size * 0.54 : size * 0.78,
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
        borderRadius: BorderRadius.circular(size >= 40 ? AppRadii.lg : AppRadii.md),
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

/// Prominent tournament identity header displayed on every sports card:
/// framed official league/tournament emblem + crisp title + optional venue.
class TournamentIdentityHeader extends StatelessWidget {
  final SportEvent event;
  final bool large;
  final bool isMobile;

  const TournamentIdentityHeader({
    super.key,
    required this.event,
    this.large = false,
    this.isMobile = false,
  });

  @override
  Widget build(BuildContext context) {
    final accent = resolveCompetitionAccentColor(event.competition, event.sport);
    final logoUrl = resolveCompetitionLogoUrl(event);
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CompetitionLogoBadge(
          logoUrl: logoUrl,
          sport: event.sport,
          accentColor: accent,
          size: large ? 34 : 28,
          withWell: true,
          isMobile: isMobile,
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                event.competition,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: large ? 14 : 13,
                  fontWeight: FontWeight.w600,
                  color: ink,
                  height: 1.15,
                ),
              ),
              if (event.venue != null && event.venue!.isNotEmpty) ...[
                const SizedBox(height: 1),
                Text(
                  event.venue!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    fontWeight: FontWeight.w400,
                    color: inkSecondary,
                    height: 1.15,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Ultra-subtle ghosted competition emblem rendered in the background of each
/// card arena to give unmistakable tournament presence without visual clutter.
class TournamentWatermarkCrest extends StatelessWidget {
  final SportEvent event;
  final double size;
  final double opacity;

  const TournamentWatermarkCrest({
    super.key,
    required this.event,
    this.size = 116,
    this.opacity = 0.065,
  });

  @override
  Widget build(BuildContext context) {
    final url = resolveCompetitionLogoUrl(event);
    final accent = resolveCompetitionAccentColor(event.competition, event.sport);

    return IgnorePointer(
      child: Opacity(
        opacity: opacity,
        child: SizedBox(
          width: size,
          height: size,
          child: (url != null && url.isNotEmpty)
              ? CachedNetworkImage(
                  imageUrl: url,
                  fit: BoxFit.contain,
                  memCacheWidth: (size * 1.8).round(),
                  placeholder: (_, _) => const SizedBox.shrink(),
                  errorWidget: (_, _, _) => Icon(
                    sportKindIcon(event.sport),
                    size: size * 0.72,
                    color: accent,
                  ),
                )
              : Icon(
                  sportKindIcon(event.sport),
                  size: size * 0.72,
                  color: accent,
                ),
        ),
      ),
    );
  }
}

/// Architectural discipline-tailored vector backdrop for non-matchup
/// Broadcast Event Pass cards (Motorsport apex lines, Tennis/Pádel court lines,
/// or subtle stadium contour arcs). Kept ultra-quiet (`6–9%` alpha).
class EventDisciplineBackdropPainter extends CustomPainter {
  final SportKind sport;
  final String competitionNormalized;
  final Color accent;

  const EventDisciplineBackdropPainter({
    required this.sport,
    required this.competitionNormalized,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = accent.withValues(alpha: 0.13);

    final faintPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = AppColors.ink.withValues(alpha: 0.05);

    if (sport == SportKind.motorsport) {
      // Sweeping racing apex curves + subtle start-grid ticks
      for (var i = 0; i < 3; i++) {
        final dy = i * 11.0;
        final path = Path()
          ..moveTo(size.width * 0.42, size.height + 6)
          ..quadraticBezierTo(
            size.width * 0.64,
            size.height * 0.24 + dy,
            size.width + 10,
            size.height * 0.14 + dy,
          );
        canvas.drawPath(path, i == 0 ? linePaint : faintPaint);
      }
      // Subtle telemetry ticks along top-right corner
      for (var i = 0; i < 5; i++) {
        final x = size.width - 20 - (i * 12.0);
        canvas.drawLine(
          Offset(x, 12),
          Offset(x + 5, 12),
          faintPaint,
        );
      }
      return;
    }

    if (sport == SportKind.padel ||
        competitionNormalized.contains('tenis') ||
        competitionNormalized.contains('atp') ||
        competitionNormalized.contains('wta') ||
        competitionNormalized.contains('padel')) {
      // Minimalist angled court baseline & service-box geometry
      final rect = Rect.fromLTWH(
        size.width * 0.56,
        14,
        size.width * 0.42,
        size.height - 28,
      );
      canvas.drawRect(rect, faintPaint);
      canvas.drawLine(
        Offset(rect.left, rect.center.dy),
        Offset(rect.right, rect.center.dy),
        linePaint,
      );
      canvas.drawLine(
        Offset(rect.center.dx, rect.top),
        Offset(rect.center.dx, rect.bottom),
        faintPaint,
      );
      return;
    }

    // Broadcast stadium contour arcs for general / cycling / combat / golf events
    final center = Offset(size.width * 0.86, size.height * 0.52);
    for (var i = 1; i <= 3; i++) {
      canvas.drawCircle(
        center,
        size.height * (0.28 * i),
        i == 2 ? linePaint : faintPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant EventDisciplineBackdropPainter oldDelegate) =>
      oldDelegate.sport != sport ||
      oldDelegate.competitionNormalized != competitionNormalized ||
      oldDelegate.accent != accent;
}

/// Custom vector Premier Padel glass-court & racket-diamond emblem used when
/// no external PNG badge is available for Padel tournaments.
class _PadelEmblemPainter extends CustomPainter {
  final Color accent;
  const _PadelEmblemPainter({required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = accent;
    final net = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = AppColors.ink.withValues(alpha: 0.78);

    // Outer glass court rectangle
    final court = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.12, h * 0.12, w * 0.76, h * 0.76),
      Radius.circular(w * 0.16),
    );
    canvas.drawRRect(court, stroke);
    // Center net line
    canvas.drawLine(Offset(w * 0.12, h * 0.50), Offset(w * 0.88, h * 0.50), net);
    // Service center line
    canvas.drawLine(
      Offset(w * 0.50, h * 0.24),
      Offset(w * 0.50, h * 0.76),
      stroke..strokeWidth = 1.1,
    );
    // Ball accent dot
    canvas.drawCircle(
      Offset(w * 0.68, h * 0.34),
      w * 0.08,
      Paint()..color = AppColors.signalAmber,
    );
  }

  @override
  bool shouldRepaint(covariant _PadelEmblemPainter oldDelegate) =>
      oldDelegate.accent != accent;
}

/// Splits a non-matchup event title (e.g. `"Spanish GP · Race"` or
/// `"Gran Premio de Italia - Clasificación"`) into headline + optional session
/// tag for the editorial Broadcast Event Pass.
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
/// sharp `BarlowCondensed` monogram fallback, matching `ChannelLogoTile`.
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

/// Formats a local [DateTime] into a concise Spanish relative countdown (e.g.
/// `En 45 min`, `En 2h 15m`, `Mañana`) for upcoming event cards.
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

String formatDayPillWeekday(DateTime day, DateTime nowLocal) {
  const short = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
  final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
  final diff = day.difference(today).inDays;
  if (diff == 0) return 'Hoy';
  if (diff == 1) return 'Mañana';
  return short[(day.weekday - 1).clamp(0, 6)];
}
