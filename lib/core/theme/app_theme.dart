import 'package:material_ui/material_ui.dart';

class AppFonts {
  static const String sans = 'IBMPlexSans';
  static const String display = 'BarlowCondensed';
}

class AppRadii {
  static const double xs = 4;
  static const double sm = 6;
  static const double md = 8;
  static const double lg = 10;
  static const double xl = 14;
  static const double pill = 999;
}

class AppMotion {
  /// Returns [Duration.zero] when the platform requests reduced motion.
  static Duration duration(BuildContext context, Duration normal) {
    return MediaQuery.disableAnimationsOf(context) ? Duration.zero : normal;
  }
}

class AppColors {
  // Broadcast & Cinema Quiet palette — calibrated matte charcoal, warm alabaster ink,
  // and a single disciplined tungsten-amber accent for time & merit.
  static const Color canvas = Color(0xFF0E0F12);
  static const Color surface = Color(0xFF15161B);
  static const Color surfaceElevated = Color(0xFF1B1D24);
  static const Color surfaceLift = Color(0xFF242731);
  static const Color cellTint = Color(0xFF121318);
  static const Color sidebarBg = Color(0xFF12141A);
  static const Color epgLiveCell = Color(0xFF131419);
  static const Color epgPlayingLiveCell = Color(0xFF191815);

  static const Color hairline = Color(0x14FFFFFF);
  static const Color hairlineStrong = Color(0x26FFFFFF);
  static const Color focusRing = Color(0xFFF3F2EE);

  static const Color ink = Color(0xFFF3F2EE);
  static const Color inkSecondary = Color(0xFF959AA7);
  static const Color inkMuted = Color(0xFF7E8494);

  static const Color signalAmber = Color(0xFFE2A83E);
  static const Color onAirRed = Color(0xFFE5484D);
  static const Color playingGreen = Color(0xFF34C77B);

  // Catalog / rating brand marks (kept out of chrome; tokens live here so UI
  // files never hardcode opaque Color(0xFF...) values).
  static const Color imdbGold = Color(0xFFD9B23B);
  static const Color letterboxdOrange = Color(0xFFFF8000);
  static const Color letterboxdGreen = Color(0xFF00E054);
  static const Color letterboxdBlue = Color(0xFF40BCF4);
  static const Color brandNetflix = Color(0xFFE50914);
  static const Color brandPrime = Color(0xFF00A8E1);
  static const Color brandDisney = Color(0xFF56C2F0);
  static const Color brandHbo = Color(0xFFD9C9F2);
  static const Color brandHulu = Color(0xFF1CE783);
  static const Color shelfNetflixA = Color(0xFF1A1214);
  static const Color shelfNetflixB = Color(0xFF131113);
  static const Color shelfPrimeA = Color(0xFF121C29);
  static const Color shelfPrimeB = Color(0xFF10151E);
  static const Color shelfDisneyA = Color(0xFF12182B);
  static const Color shelfDisneyB = Color(0xFF101420);
  static const Color shelfHboA = Color(0xFF1C1429);
  static const Color shelfHboB = Color(0xFF14111D);
  static const Color shelfAppleA = Color(0xFF1E2028);
  static const Color shelfAppleB = Color(0xFF16181F);
  static const Color shelfHuluA = Color(0xFF101F1A);
  static const Color shelfHuluB = Color(0xFF0E1714);

  // Thematic gradient pairs for Live TV channel cards (Option D)
  static const Color liveCardFootballA = Color(0xFF133828);
  static const Color liveCardFootballB = Color(0xFF0C1814);
  static const Color liveCardSportsBlueA = Color(0xFF172C52);
  static const Color liveCardSportsBlueB = Color(0xFF0E1526);
  static const Color liveCardSportsAmberA = Color(0xFF332515);
  static const Color liveCardSportsAmberB = Color(0xFF17120D);
  static const Color liveCardCinemaA = Color(0xFF30172B);
  static const Color liveCardCinemaB = Color(0xFF160E17);
  static const Color liveCardNewsA = Color(0xFF1C2736);
  static const Color liveCardNewsB = Color(0xFF10151D);
  static const Color liveCardKidsA = Color(0xFF153038);
  static const Color liveCardKidsB = Color(0xFF0E181D);
  static const Color liveCardNeutralA = Color(0xFF21242F);
  static const Color liveCardNeutralB = Color(0xFF13151B);

  // Compact episode card active/resume warm-amber tint (Option 1)
  static const Color episodeCardActiveA = Color(0xFF282115);
  static const Color episodeCardActiveB = Color(0xFF171513);

  // Cast/crew circular avatar fallback gradients (Option A)
  static const Color avatarDirectorA = Color(0xFF2E2417);
  static const Color avatarDirectorB = Color(0xFF191511);
  static const Color avatarActorA = Color(0xFF232836);
  static const Color avatarActorB = Color(0xFF151821);

  // Backwards-compatible aliases (keeps tests and any untouched references compiling)
  static const Color bgVoid = canvas;
  static const Color bgSurface = surface;
  static const Color bgPanel = surface;
  static const Color bgElevated = surfaceElevated;
  static const Color bgCardHover = surfaceLift;
  static const Color bgCell = canvas;
  static const Color bgCellAlt = cellTint;
  static const Color borderSubtle = hairline;
  static const Color borderStrong = hairlineStrong;
  static const Color borderFocus = focusRing;
  static const Color accentCyan = signalAmber;
  static const Color accentBluePill = surfaceLift;
  static const Color accentEmerald = playingGreen;
  static const Color accentAmber = signalAmber;
  static const Color accentLive = onAirRed;
  static const Color textPrimary = ink;
  static const Color textSecondary = inkSecondary;
  static const Color textMuted = inkMuted;
}

class AppTheme {
  static ThemeData dark() {
    final base = ThemeData.dark(useMaterial3: true);
    final baseTextTheme = base.textTheme.apply(
      fontFamily: AppFonts.sans,
      bodyColor: AppColors.ink,
      displayColor: AppColors.ink,
    );

    return base.copyWith(
      scaffoldBackgroundColor: AppColors.canvas,
      canvasColor: AppColors.surface,
      textTheme: baseTextTheme,
      primaryTextTheme: baseTextTheme,
      focusColor: AppColors.ink.withValues(alpha: 0.10),
      hoverColor: AppColors.ink.withValues(alpha: 0.06),
      highlightColor: AppColors.ink.withValues(alpha: 0.09),
      splashColor: AppColors.ink.withValues(alpha: 0.08),
      dividerColor: AppColors.hairline,
      colorScheme: const ColorScheme.dark(
        primary: AppColors.ink,
        onPrimary: AppColors.canvas,
        secondary: AppColors.signalAmber,
        onSecondary: AppColors.canvas,
        surface: AppColors.surface,
        onSurface: AppColors.ink,
        error: AppColors.onAirRed,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return AppColors.surfaceElevated;
            }
            if (states.contains(WidgetState.hovered)) {
              return Colors.white;
            }
            return AppColors.ink;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return AppColors.inkMuted;
            }
            return AppColors.canvas;
          }),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: AppColors.signalAmber, width: 2.0);
            }
            return BorderSide.none;
          }),
          padding: WidgetStateProperty.all(
            const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          ),
          textStyle: WidgetStateProperty.all(
            const TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return AppColors.surfaceLift;
            }
            if (states.contains(WidgetState.hovered)) {
              return AppColors.ink.withValues(alpha: 0.08);
            }
            return AppColors.ink.withValues(alpha: 0.05);
          }),
          foregroundColor: WidgetStateProperty.all(AppColors.ink),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: AppColors.focusRing, width: 1.6);
            }
            return BorderSide.none;
          }),
          padding: WidgetStateProperty.all(
            const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
          ),
          textStyle: WidgetStateProperty.all(
            const TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return AppColors.surfaceLift;
            }
            if (states.contains(WidgetState.hovered)) {
              return AppColors.ink.withValues(alpha: 0.07);
            }
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused) ||
                states.contains(WidgetState.hovered)) {
              return AppColors.ink;
            }
            return AppColors.inkSecondary;
          }),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: AppColors.focusRing, width: 1.5);
            }
            return BorderSide.none;
          }),
          textStyle: WidgetStateProperty.all(
            const TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return AppColors.surfaceLift;
            }
            if (states.contains(WidgetState.hovered)) {
              return AppColors.ink.withValues(alpha: 0.07);
            }
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return AppColors.ink;
            }
            return null;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: AppColors.focusRing, width: 1.5);
            }
            return BorderSide.none;
          }),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: AppColors.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        elevation: 16,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: AppColors.hairlineStrong),
        ),
        textStyle: const TextStyle(
          fontFamily: AppFonts.sans,
          fontSize: 13,
          color: AppColors.ink,
        ),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.all(
          AppColors.ink.withValues(alpha: 0.18),
        ),
        thickness: WidgetStateProperty.all(4),
        radius: const Radius.circular(4),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surfaceElevated,
        hintStyle: const TextStyle(
          fontFamily: AppFonts.sans,
          color: AppColors.inkMuted,
          fontSize: 13,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.focusRing, width: 1.4),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
      ),
    );
  }
}
