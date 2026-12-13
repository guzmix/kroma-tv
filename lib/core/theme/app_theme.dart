import 'package:material_ui/material_ui.dart';

class AppColors {
  // Refined midnight slate-navy palette matching modern IPTV desktop/TV layout
  static const Color bgVoid = Color(0xFF090F17);
  static const Color bgSurface = Color(0xFF0E1622);
  static const Color bgPanel = Color(0xFF121C2B);
  static const Color bgElevated = Color(0xFF172335);
  static const Color bgCardHover = Color(0xFF1D2C42);
  static const Color bgCell = Color(0xFF101926);
  static const Color bgCellAlt = Color(0xFF131E2E);

  static const Color borderSubtle = Color(0xFF1E2D42);
  static const Color borderStrong = Color(0xFF2B3E58);
  static const Color borderFocus = Color(0xFF38BDF8);

  static const Color accentCyan = Color(0xFF38BDF8);
  static const Color accentBluePill = Color(0xFF14324D);
  static const Color accentEmerald = Color(0xFF10D992);
  static const Color accentAmber = Color(0xFFF5B731);
  static const Color accentLive = Color(0xFFFF4D5E);

  static const Color textPrimary = Color(0xFFF1F5FB);
  static const Color textSecondary = Color(0xFF97A9C2);
  static const Color textMuted = Color(0xFF5F728D);
}

class AppTheme {
  static ThemeData dark() {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: AppColors.bgVoid,
      canvasColor: AppColors.bgSurface,
      focusColor: AppColors.accentCyan.withValues(alpha: 0.14),
      hoverColor: AppColors.accentCyan.withValues(alpha: 0.08),
      highlightColor: AppColors.accentCyan.withValues(alpha: 0.12),
      colorScheme: const ColorScheme.dark(
        primary: AppColors.accentCyan,
        secondary: AppColors.accentEmerald,
        surface: AppColors.bgSurface,
        error: AppColors.accentLive,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: AppColors.accentCyan, width: 2.0);
            }
            return BorderSide.none;
          }),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return AppColors.accentCyan.withValues(alpha: 0.14);
            }
            return null;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: AppColors.accentCyan, width: 1.8);
            }
            return const BorderSide(color: AppColors.borderStrong, width: 1.0);
          }),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return AppColors.accentCyan.withValues(alpha: 0.14);
            }
            return null;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: AppColors.accentCyan, width: 1.6);
            }
            return BorderSide.none;
          }),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return AppColors.accentCyan.withValues(alpha: 0.16);
            }
            return null;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return Colors.white;
            }
            return null;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: AppColors.accentCyan, width: 1.6);
            }
            return BorderSide.none;
          }),
        ),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: AppColors.bgSurface,
        surfaceTintColor: Colors.transparent,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.all(
          AppColors.textMuted.withValues(alpha: 0.4),
        ),
        thickness: WidgetStateProperty.all(5),
        radius: const Radius.circular(4),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.bgElevated,
        hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 12.5),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: AppColors.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: AppColors.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: AppColors.accentCyan, width: 1.4),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
      ),
    );
  }
}
