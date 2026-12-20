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
